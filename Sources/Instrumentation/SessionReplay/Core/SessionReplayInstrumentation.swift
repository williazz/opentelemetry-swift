/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
import Sessions

/// Records what the app shows as wireframes in OpenTelemetry log records, so a player can rebuild
/// each session's screens from logs alone, with no screen recording.
public final class SessionReplayInstrumentation: @unchecked Sendable {
  public let config: SessionReplayConfig
  let pipeline: ReplayPipeline
  private let sessionManager: SessionManager
  private let screenName: ReplayScreenName
  private var observers: [NSObjectProtocol] = []
  private let lock = NSLock()
  private var running = false

  /// Creates replay over a custom capture source, such as one for another UI framework.
  public init(config: SessionReplayConfig = .default,
              source: ReplayCaptureSource,
              loggerProvider: LoggerProvider = OpenTelemetry.instance.loggerProvider,
              sessionManager: SessionManager? = nil) {
    let sessionManager = sessionManager ?? SessionManagerProvider.getInstance()
    self.config = config
    self.sessionManager = sessionManager
    let logger = loggerProvider.loggerBuilder(instrumentationScopeName: ReplayConstants.instrumentationScope)
      .setInstrumentationVersion(Self.instrumentationVersion)
      .build()
    let screenName = ReplayScreenName()
    self.screenName = screenName
    pipeline = ReplayPipeline(config: config, source: source, logger: logger,
                              currentSession: { Self.replaySession(of: sessionManager.peekSession()) },
                              currentScreenName: { screenName.current })
  }

  static let instrumentationVersion = "0.1.0"

  static func replaySession(of session: Session?) -> ReplaySession? {
    guard let session, !session.isExpired() else { return nil }
    return ReplaySession(id: session.id, isSampled: session.samplingDecision.isSampled)
  }

  public var isRunning: Bool { lock.withLock { running } }

  private static let runningLock = NSLock()
  nonisolated(unsafe) private static var runningInstances = 0

  /// Whether any instance is capturing, so the agent doesn't start a second one.
  package static var isAnyRunning: Bool {
    runningLock.withLock { runningInstances > 0 }
  }

  /// Starts capturing, and a session if none is active. Walks run on the main thread; everything
  /// else runs on a background queue.
  public func start() {
    let shouldStart: Bool = lock.withLock {
      defer { running = true }
      return !running
    }
    guard shouldStart else { return }
    Self.runningLock.withLock { Self.runningInstances += 1 }
    recordActivity()
    pipeline.start()
  }

  /// Resumes capturing after the app returns to the foreground, with a full snapshot and a new
  /// session if the last one expired.
  func resume() {
    guard isRunning else { return }
    recordActivity()
    pipeline.requestSnapshot()
    pipeline.start()
  }

  /// Stops capturing. Records already emitted stay with the logger provider's processors.
  public func stop() {
    let wasRunning: Bool = lock.withLock {
      defer { running = false }
      return running
    }
    if wasRunning {
      Self.runningLock.withLock { Self.runningInstances -= 1 }
    }
    pipeline.stop()
  }

  /// Records touches, which count as session activity, and brings the next walk forward.
  public func recordTouches(_ touches: [ReplayTouch]) {
    guard isRunning, !touches.isEmpty else { return }
    recordActivity()
    pipeline.touched(touches)
  }

  /// Walks only peek at the session, so an idle screen never keeps one alive. Launch, foreground
  /// and touches are user activity: they start a session or extend it, on the capture queue so
  /// the next walk's records carry it.
  private func recordActivity() {
    let sessionManager = sessionManager
    pipeline.captureQueue.async { _ = sessionManager.getSession() }
  }

  func recordClick(_ click: ReplayClick) {
    guard isRunning else { return }
    pipeline.clicked(click)
  }

  /// Makes the next record a full snapshot.
  public func requestSnapshot() {
    pipeline.requestSnapshot()
  }

  func addObserver(_ observer: NSObjectProtocol) {
    lock.withLock { observers.append(observer) }
  }

  deinit {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
  }
}
