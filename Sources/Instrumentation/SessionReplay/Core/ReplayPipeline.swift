/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// What one walk of the view tree found. The walk fills it on the main thread; `finish`, when
/// set, runs afterwards on the capture queue to do slower work, such as hashing images.
public struct ReplayCapture: @unchecked Sendable {
  public var viewport: ReplayViewport
  public var screen: String?
  public var wireframes: [CapturedWireframe]
  /// Animations and scroll views that move wireframes listing them in `CapturedWireframe.groups`.
  public var groups: [CapturedGroup]
  /// Scroll offsets sampled since the previous capture.
  public var scrollSamples: [ReplayScrollSample]
  public var finish: ((inout [CapturedWireframe]) -> [ReplayResource])?
  /// Main-thread time spent outside the walk producing what it found, such as another renderer's
  /// own walk, counted with the walk's.
  public var additionalMainThreadMicros = 0
  /// Whether the walk left reading unfinished, such as a display list it ran out of budget for, so
  /// the next walk should come soon to finish it.
  public var readsPending = false

  public init(viewport: ReplayViewport, screen: String?, wireframes: [CapturedWireframe], groups: [CapturedGroup] = [],
              scrollSamples: [ReplayScrollSample] = [], finish: ((inout [CapturedWireframe]) -> [ReplayResource])? = nil) {
    self.viewport = viewport
    self.screen = screen
    self.wireframes = wireframes
    self.groups = groups
    self.scrollSamples = scrollSamples
    self.finish = finish
  }
}

/// Walks the app's view tree on the main thread. Returns `nil` when there is nothing to capture,
/// as when no window is on screen.
@MainActor
public protocol ReplayCaptureSource: AnyObject {
  func capture() -> ReplayCapture?
}

/// Drives capture: walks on the main thread when the scheduler says so, then masks, culls, diffs,
/// encodes and emits on a serial background queue, so the main thread pays for the walk alone.
final class ReplayPipeline: @unchecked Sendable {
  let config: SessionReplayConfig
  let captureQueue: DispatchQueue
  private let source: ReplayCaptureSource
  private let recorder: ReplayRecorder
  private let uptime: @Sendable () -> TimeInterval
  private let currentScreenName: @Sendable () -> String?
  private let scheduleOnMain: @Sendable (TimeInterval, @escaping @Sendable @MainActor () -> Void) -> Void
  private let lock = NSLock()
  private var scheduler: ReplayScheduler
  private var generation = 0
  private var isRunning = false
  private var pendingCaptures = 0
  private var walkWaits = false
  private var lastWalk: TimeInterval?
  private var replaying = false
  private var replayStartHandler: (@Sendable @MainActor () -> Void)?
  /// Called on the main queue when a replayed session starts, so web views send full snapshots.
  var onReplayStart: (@Sendable @MainActor () -> Void)? {
    get { lock.withLock { replayStartHandler } }
    set { lock.withLock { replayStartHandler = newValue } }
  }
  /// Past this many pending captures, walks slow to one per `maximumInterval`.
  static let slowingPendingCaptures = 2
  static let maximumPendingCaptures = 16

  init(config: SessionReplayConfig, source: ReplayCaptureSource, logger: Logger,
       currentSession: @escaping @Sendable () -> ReplaySession?,
       currentScreenName: @escaping @Sendable () -> String? = { nil },
       captureQueue: DispatchQueue = DispatchQueue(label: "io.opentelemetry.sessionreplay.capture", qos: .utility),
       uptime: @escaping @Sendable () -> TimeInterval = ReplayPipeline.systemUptime,
       scheduleOnMain: @escaping @Sendable (TimeInterval, @escaping @Sendable @MainActor () -> Void) -> Void = ReplayPipeline.mainQueueSchedule) {
    self.config = config
    self.source = source
    self.captureQueue = captureQueue
    self.uptime = uptime
    self.currentScreenName = currentScreenName
    self.scheduleOnMain = scheduleOnMain
    recorder = ReplayRecorder(config: config, logger: logger, currentSession: currentSession)
    scheduler = ReplayScheduler(config: config, now: uptime())
    recorder.onSessionChange = { [weak self] replayed in self?.sessionChanged(replayed: replayed) }
  }

  /// Whether the current session is replayed, as of the last record.
  var replaysSession: Bool { lock.withLock { replaying } }

  private func sessionChanged(replayed: Bool) {
    let handler: (@Sendable @MainActor () -> Void)? = lock.withLock {
      replaying = replayed
      return replayStartHandler
    }
    guard replayed, let handler else { return }
    scheduleOnMain(0, handler)
  }

  /// Emits rrweb events a web view's page posted.
  func web(_ batch: ReplayWebBatch) {
    guard lock.withLock({ isRunning }) else { return }
    captureQueue.async { [recorder] in recorder.recordWeb(batch) }
  }

  @Sendable static func systemUptime() -> TimeInterval {
    Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
  }

  @Sendable static func mainQueueSchedule(after delay: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
      MainActor.assumeIsolated { work() }
    }
  }

  /// Starts walking on the main queue.
  func start() {
    lock.withLock { isRunning = true }
    ReplayTrace.shared?.watch(captureQueue: captureQueue)
    ReplayTrace.shared?.note("start")
    requestSnapshot()
    scheduleTick(after: 0)
  }

  func stop() {
    ReplayTrace.shared?.note("stop")
    lock.withLock {
      isRunning = false
      generation += 1
    }
  }

  /// Records touches and brings the next walk forward.
  func touched(_ touches: [ReplayTouch]) {
    let now = uptime()
    let delay: TimeInterval? = lock.withLock {
      guard isRunning else { return nil }
      scheduler.touched(at: now)
      return scheduler.delay(from: now)
    }
    ReplayTrace.shared?.note("touch", (delay ?? -1) * 1000, Double(touches.count))
    captureQueue.async { [recorder] in recorder.addTouches(touches) }
    if let delay { scheduleTick(after: delay) }
  }

  /// Brings the next walk forward because a layer changed. Call it once per change burst: the
  /// capture source clears its flag when it walks.
  func changed() {
    let now = uptime()
    let delay: TimeInterval? = lock.withLock {
      guard isRunning, scheduler.changed(at: now) else { return nil }
      return scheduler.delay(from: now)
    }
    ReplayTrace.shared?.note("changed", (delay ?? -1) * 1000)
    if let delay { scheduleTick(after: delay) }
  }

  /// Emits a completed tap as a click event.
  func clicked(_ click: ReplayClick) {
    guard lock.withLock({ isRunning }) else { return }
    let screenName = currentScreenName()
    captureQueue.async { [recorder] in recorder.click(click, screenName: screenName) }
  }

  /// Makes the next record a full snapshot.
  func requestSnapshot() {
    captureQueue.async { [recorder] in recorder.requestSnapshot() }
  }

  /// Walks the view tree now, schedules the next walk, and hands the result to the capture queue.
  /// While `slowingPendingCaptures` captures wait on the queue, walks come one per
  /// `maximumInterval`; while `maximumPendingCaptures` wait, the walk waits for one to finish.
  @MainActor
  func walk() {
    let now = uptime()
    let wait: (waits: Bool, retry: TimeInterval?) = lock.withLock {
      if pendingCaptures >= Self.maximumPendingCaptures {
        walkWaits = true
        return (true, nil)
      }
      if pendingCaptures >= Self.slowingPendingCaptures, let lastWalk, now - lastWalk < config.maximumInterval {
        walkWaits = true
        return (true, lastWalk + config.maximumInterval - now)
      }
      pendingCaptures += 1
      lastWalk = now
      return (false, nil)
    }
    guard !wait.waits else {
      ReplayTrace.shared?.note("waits", (wait.retry ?? -1) * 1000)
      if let retry = wait.retry { scheduleTick(after: retry) }
      return
    }
    let start = uptime()
    let capture = source.capture()
    let duration = uptime() - start
    ReplayTrace.shared?.walked(startedAt: start, ms: duration * 1000, mode: RunLoop.main.currentMode?.rawValue ?? "none")
    let micros = Int((duration * 1_000_000).rounded()) + (capture?.additionalMainThreadMicros ?? 0)
    let timestamp = Date()
    let screenName = currentScreenName()
    let next: TimeInterval? = lock.withLock {
      scheduler.walked(at: start, duration: duration)
      if capture?.readsPending == true { scheduler.readsPending(afterWalkAt: start) }
      return isRunning ? scheduler.delay(from: uptime()) : nil
    }
    if let next { scheduleTick(after: next) }
    captureQueue.async { [self] in
      let cqStart = uptime()
      ReplayTrace.shared?.note("cqStart", (cqStart - start) * 1000)
      recorder.countWalk(mainThreadMicros: micros)
      var changed = false
      if var capture {
        let resources = capture.finish?(&capture.wireframes) ?? []
        ReplayTrace.shared?.note("cqFinish", (uptime() - cqStart) * 1000, Double(resources.count))
        let frame = ReplayFrameBuilder.frame(timestamp: timestamp, viewport: capture.viewport, screen: capture.screen,
                                             captured: capture.wireframes, groups: capture.groups, privacy: config.privacy,
                                             maximumWireframes: config.maximumWireframes)
        recorder.addScrollSamples(capture.scrollSamples)
        changed = recorder.record(frame, resources: resources, screenName: screenName)
      }
      if !changed { recorder.flushTouches(at: timestamp) }
      let delay: TimeInterval? = lock.withLock {
        pendingCaptures -= 1
        let moved = scheduler.found(changed: changed, inWalkAt: start)
        let resumes = walkWaits
        walkWaits = false
        return isRunning && (moved || resumes) ? scheduler.delay(from: uptime()) : nil
      }
      ReplayTrace.shared?.note(capture == nil ? "cqNil" : changed ? "cqChanged" : "cqSame", (delay ?? -1) * 1000, (uptime() - cqStart) * 1000)
      if let delay { scheduleTick(after: delay) }
    }
  }

  private func scheduleTick(after delay: TimeInterval) {
    let token: Int = lock.withLock {
      generation += 1
      return generation
    }
    ReplayTrace.shared?.note("sched", delay * 1000, Double(token))
    let due = uptime() + delay
    scheduleOnMain(delay) { [weak self] in
      guard let self else { return }
      let shouldWalk = lock.withLock { isRunning && generation == token }
      ReplayTrace.shared?.note(shouldWalk ? "fire" : "stale", (uptime() - due) * 1000, Double(token))
      if shouldWalk { walk() }
    }
  }
}
