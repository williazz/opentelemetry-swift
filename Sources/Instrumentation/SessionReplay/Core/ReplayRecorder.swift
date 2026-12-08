/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// The session a record belongs to, and whether that session is replayed.
public struct ReplaySession: Equatable, Sendable {
  public var id: String
  public var isSampled: Bool

  public init(id: String, isSampled: Bool) {
    self.id = id
    self.isSampled = isSampled
  }
}

/// Turns frames into log records: a full snapshot when a session's replay starts, when the
/// viewport changes, when most of the screen changed and every `fullSnapshotInterval`; a mutation
/// otherwise; nothing when nothing changed. Not thread-safe: call it from one serial queue.
final class ReplayRecorder: @unchecked Sendable {
  /// A mutation that adds or updates more than this share of a frame's wireframes is sent as a
  /// snapshot instead, when the snapshot is no larger.
  static let snapshotThreshold = 0.5

  private let config: SessionReplayConfig
  private let logger: Logger
  private let currentSession: @Sendable () -> ReplaySession?

  private var sessionId: String?
  private var sessionIsReplayed = false
  private var sequence = 0
  /// `session.replay.web` records count in their own sequence, so viewers that skip them see no gap.
  private var webSequence = 0
  private var last: ReplayFrame?
  private var lastScreenName: String?
  private var lastSnapshot: Date = .distantPast
  private var sentResources: Set<String> = []
  private var pendingTouches: [ReplayTouch] = []
  private var pendingScrollSamples: [ReplayScrollSample] = []
  private var sentAnimations: Set<String> = []
  private var needsSnapshot = true
  private var webBudget: ReplayWebBudget
  private(set) var stats = ReplayCaptureStats()
  /// Called with whether the new session is replayed, each time the session changes.
  var onSessionChange: ((Bool) -> Void)?

  init(config: SessionReplayConfig, logger: Logger, currentSession: @escaping @Sendable () -> ReplaySession?) {
    self.config = config
    self.logger = logger
    self.currentSession = currentSession
    webBudget = ReplayWebBudget(bytesPerMinute: 2 * config.webViewBytesPerMinute)
  }

  /// Emits a web view's rrweb events as `session.replay.web` records, split into chunks when large.
  /// Returns whether the current session is replayed.
  @discardableResult
  func recordWeb(_ batch: ReplayWebBatch, receivedAt now: Date = Date()) -> Bool {
    guard config.capturesWebViews, let session = activeSession() else { return false }
    guard webBudget.admit(viewId: batch.viewId, bytes: batch.events.utf8.count, at: now) else { return true }
    let dropped = webBudget.takeDropped(viewId: batch.viewId)
    for body in ReplayWebEncoder.bodies(batch, dropped: dropped) {
      emit(ReplayConstants.webEvent, body: body, at: batch.timestamp, session: session)
    }
    return true
  }

  /// Counts one walk of the view tree and the main-thread time it took.
  func countWalk(mainThreadMicros: Int) {
    stats.walks += 1
    stats.mainThreadMicros += mainThreadMicros
    stats.slowestWalkMicros = max(stats.slowestWalkMicros, mainThreadMicros)
  }

  func addTouches(_ touches: [ReplayTouch]) {
    guard config.recordsTouches else { return }
    pendingTouches.append(contentsOf: touches)
  }

  func addScrollSamples(_ samples: [ReplayScrollSample]) {
    pendingScrollSamples.append(contentsOf: samples)
  }

  /// Makes the next record a full snapshot, as after the app returns to the foreground.
  func requestSnapshot() {
    needsSnapshot = true
  }

  /// Emits a completed tap as `app.widget.click` when the tapped view has an identifier, and as
  /// `app.screen.click` otherwise.
  func click(_ click: ReplayClick, screenName: String?) {
    guard config.recordsTouches, let session = activeSession() else { return }
    var attributes: [String: AttributeValue] = [
      SemanticConventions.Session.id.rawValue: .string(session.id),
      SemanticConventions.App.screenCoordinateX.rawValue: .int(click.x),
      SemanticConventions.App.screenCoordinateY.rawValue: .int(click.y),
    ]
    if let widgetId = click.widgetId { attributes[SemanticConventions.App.widgetId.rawValue] = .string(widgetId) }
    if let screenName { attributes[SemanticConventions.App.screenName.rawValue] = .string(screenName) }
    logger.logRecordBuilder()
      .setEventName(click.widgetId == nil ? ReplayConstants.screenClickEvent : ReplayConstants.widgetClickEvent)
      .setTimestamp(click.timestamp)
      .setAttributes(attributes)
      .emit()
  }

  /// Records `frame` and returns whether it differed from the previous one. `screenName`, the
  /// Screen instrumentation's current screen when the frame was walked, becomes `app.screen.name`.
  @discardableResult
  func record(_ frame: ReplayFrame, resources: [ReplayResource] = [], screenName: String? = nil) -> Bool {
    guard let session = activeSession() else {
      pendingTouches.removeAll()
      pendingScrollSamples.removeAll()
      return false
    }
    lastScreenName = screenName
    if config.privacy.images == .content {
      for resource in resources where !sentResources.contains(resource.id) {
        sentResources.insert(resource.id)
        emit(ReplayConstants.resourceEvent, body: ReplayEncoder.resource(resource), at: frame.timestamp, session: session)
      }
    }

    let motion = takeMotion()
    guard let last, !needsSnapshot, last.viewport == frame.viewport,
          frame.timestamp.timeIntervalSince(lastSnapshot) < config.fullSnapshotInterval else {
      emitSnapshot(frame, session: session)
      if !motion.isEmpty { emitMutation(WireframeMutation(), frame: frame, motion: motion, session: session) }
      return true
    }

    let mutation = WireframeDiff.mutation(from: last.wireframes, to: frame.wireframes)
    let animations = unsentAnimations(in: frame)
    let scrollsChanged = !Self.sameScrolls(last, frame)
    let changed = !mutation.isEmpty || last.screen != frame.screen || !animations.isEmpty || scrollsChanged
    guard changed || !motion.isEmpty else { return false }
    let mutationBody = mutationBody(mutation, frame: frame, motion: motion, animations: animations,
                                    scrolls: scrollsChanged ? frame.scrolls : nil)
    let touchedShare = Double(mutation.additions.count + mutation.updates.count) / Double(max(1, frame.wireframes.count))
    if touchedShare > Self.snapshotThreshold {
      let snapshotBody = ReplayEncoder.snapshot(frame, stats: stats)
      if snapshotBody.utf8.count <= mutationBody.utf8.count {
        emitSnapshot(frame, body: snapshotBody, session: session)
        if !motion.isEmpty { emitMutation(WireframeMutation(), frame: frame, motion: motion, session: session) }
        return true
      }
    }
    markSent(animations)
    emit(ReplayConstants.mutationEvent, body: mutationBody, at: frame.timestamp, session: session)
    self.last = frame
    return changed
  }

  /// Sends pending touches and scroll samples on their own, as when the screen has not changed
  /// since they began.
  func flushTouches(at timestamp: Date) {
    guard !pendingTouches.isEmpty || !pendingScrollSamples.isEmpty, let last, let session = activeSession() else { return }
    var frame = last
    frame.timestamp = timestamp
    emitMutation(WireframeMutation(), frame: frame, motion: takeMotion(), session: session)
    self.last = frame
  }

  private struct Motion {
    var touches: [ReplayTouch]
    var scrollSamples: [ReplayScrollSample]
    var isEmpty: Bool { touches.isEmpty && scrollSamples.isEmpty }
  }

  private func takeMotion() -> Motion {
    defer {
      pendingTouches.removeAll()
      pendingScrollSamples.removeAll()
    }
    return Motion(touches: pendingTouches, scrollSamples: pendingScrollSamples)
  }

  private static func animationKey(_ entry: (range: ReplayRange, animation: ReplayAnimation)) -> String {
    "\(entry.range.first):\(entry.animation.keyPath.rawValue):\(ReplayEncoder.milliseconds(entry.animation.begin))"
  }

  private func unsentAnimations(in frame: ReplayFrame) -> [(range: ReplayRange, animation: ReplayAnimation)] {
    frame.animations.filter { !sentAnimations.contains(Self.animationKey($0)) }
  }

  private func markSent(_ animations: [(range: ReplayRange, animation: ReplayAnimation)]) {
    for entry in animations { sentAnimations.insert(Self.animationKey(entry)) }
  }

  private static func sameScrolls(_ lhs: ReplayFrame, _ rhs: ReplayFrame) -> Bool {
    lhs.scrolls.map(\.range) == rhs.scrolls.map(\.range) && lhs.scrolls.map(\.scroll) == rhs.scrolls.map(\.scroll)
  }

  private func activeSession() -> ReplaySession? {
    guard let session = currentSession() else { return nil }
    if session.id != sessionId {
      sessionId = session.id
      sessionIsReplayed = session.isSampled && ReplaySampler.isSampled(sessionId: session.id, rate: config.sampleRate)
      sequence = 0
      webSequence = 0
      last = nil
      sentResources.removeAll()
      sentAnimations.removeAll()
      webBudget.reset()
      needsSnapshot = true
      onSessionChange?(sessionIsReplayed)
    }
    return sessionIsReplayed ? session : nil
  }

  private func emitSnapshot(_ frame: ReplayFrame, body: String? = nil, session: ReplaySession) {
    emit(ReplayConstants.snapshotEvent, body: body ?? ReplayEncoder.snapshot(frame, stats: stats), at: frame.timestamp, session: session)
    markSent(frame.animations)
    last = frame
    lastSnapshot = frame.timestamp
    needsSnapshot = false
  }

  private func emitMutation(_ mutation: WireframeMutation, frame: ReplayFrame, motion: Motion, session: ReplaySession) {
    emit(ReplayConstants.mutationEvent, body: mutationBody(mutation, frame: frame, motion: motion), at: frame.timestamp,
         session: session)
  }

  private func mutationBody(_ mutation: WireframeMutation, frame: ReplayFrame, motion: Motion,
                            animations: [(range: ReplayRange, animation: ReplayAnimation)] = [],
                            scrolls: [(range: ReplayRange, scroll: ReplayScroll)]? = nil) -> String {
    let screen: String?? = last?.screen == frame.screen ? nil : .some(frame.screen)
    return ReplayEncoder.mutation(mutation, timestamp: frame.timestamp, screen: screen, viewport: nil, touches: motion.touches,
                                  animations: animations, scrolls: scrolls, scrollSamples: motion.scrollSamples, stats: stats)
  }

  private func emit(_ eventName: String, body: String, at timestamp: Date, session: ReplaySession) {
    let isWeb = eventName == ReplayConstants.webEvent
    var attributes: [String: AttributeValue] = [
      SemanticConventions.Session.id.rawValue: .string(session.id),
      ReplayConstants.formatAttribute: .string(isWeb ? ReplayConstants.webFormat : ReplayConstants.format),
      ReplayConstants.versionAttribute: .int(isWeb ? ReplayWebEncoder.version : ReplayEncoder.version),
      ReplayConstants.sequenceAttribute: .int(isWeb ? webSequence : sequence),
    ]
    if eventName != ReplayConstants.resourceEvent, !isWeb, let lastScreenName {
      attributes[SemanticConventions.App.screenName.rawValue] = .string(lastScreenName)
    }
    logger.logRecordBuilder()
      .setEventName(eventName)
      .setTimestamp(timestamp)
      .setBody(.string(body))
      .setAttributes(attributes)
      .emit()
    if isWeb { webSequence += 1 } else { sequence += 1 }
    if eventName != ReplayConstants.resourceEvent, !isWeb { stats.slowestWalkMicros = 0 }
  }
}
