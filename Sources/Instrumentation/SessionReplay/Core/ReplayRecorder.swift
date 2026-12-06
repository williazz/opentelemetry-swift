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
  private var last: ReplayFrame?
  private var lastSnapshot: Date = .distantPast
  private var sentResources: Set<String> = []
  private var pendingTouches: [ReplayTouch] = []
  private var needsSnapshot = true
  private(set) var stats = ReplayCaptureStats()

  init(config: SessionReplayConfig, logger: Logger, currentSession: @escaping @Sendable () -> ReplaySession?) {
    self.config = config
    self.logger = logger
    self.currentSession = currentSession
  }

  /// Counts one walk of the view tree and the main-thread time it took.
  func countWalk(mainThreadMicros: Int) {
    stats.walks += 1
    stats.mainThreadMicros += mainThreadMicros
  }

  func addTouches(_ touches: [ReplayTouch]) {
    guard config.recordsTouches else { return }
    pendingTouches.append(contentsOf: touches)
  }

  /// Makes the next record a full snapshot, as after the app returns to the foreground.
  func requestSnapshot() {
    needsSnapshot = true
  }

  /// Records `frame` and returns whether it differed from the previous one.
  @discardableResult
  func record(_ frame: ReplayFrame, resources: [ReplayResource] = []) -> Bool {
    guard let session = activeSession() else {
      pendingTouches.removeAll()
      return false
    }
    if config.privacy.images == .content {
      for resource in resources where !sentResources.contains(resource.id) {
        sentResources.insert(resource.id)
        emit(ReplayConstants.resourceEvent, body: ReplayEncoder.resource(resource), at: frame.timestamp, session: session)
      }
    }

    let touches = pendingTouches
    pendingTouches.removeAll()

    guard let last, !needsSnapshot, last.viewport == frame.viewport,
          frame.timestamp.timeIntervalSince(lastSnapshot) < config.fullSnapshotInterval else {
      emitSnapshot(frame, session: session)
      if !touches.isEmpty { emitMutation(WireframeMutation(), frame: frame, touches: touches, session: session) }
      return true
    }

    let mutation = WireframeDiff.mutation(from: last.wireframes, to: frame.wireframes)
    let changed = !mutation.isEmpty || last.screen != frame.screen
    guard changed || !touches.isEmpty else { return false }
    let mutationBody = mutationBody(mutation, frame: frame, touches: touches)
    let touchedShare = Double(mutation.additions.count + mutation.updates.count) / Double(max(1, frame.wireframes.count))
    if touchedShare > Self.snapshotThreshold {
      let snapshotBody = ReplayEncoder.snapshot(frame, stats: stats)
      if snapshotBody.utf8.count <= mutationBody.utf8.count {
        emitSnapshot(frame, body: snapshotBody, session: session)
        if !touches.isEmpty { emitMutation(WireframeMutation(), frame: frame, touches: touches, session: session) }
        return true
      }
    }
    emit(ReplayConstants.mutationEvent, body: mutationBody, at: frame.timestamp, session: session)
    self.last = frame
    return changed
  }

  /// Sends pending touches on their own, as when the screen has not changed since they began.
  func flushTouches(at timestamp: Date) {
    guard !pendingTouches.isEmpty, let last, let session = activeSession() else { return }
    var frame = last
    frame.timestamp = timestamp
    let touches = pendingTouches
    pendingTouches.removeAll()
    emitMutation(WireframeMutation(), frame: frame, touches: touches, session: session)
    self.last = frame
  }

  private func activeSession() -> ReplaySession? {
    guard let session = currentSession() else { return nil }
    if session.id != sessionId {
      sessionId = session.id
      sessionIsReplayed = session.isSampled && ReplaySampler.isSampled(sessionId: session.id, rate: config.sampleRate)
      sequence = 0
      last = nil
      sentResources.removeAll()
      needsSnapshot = true
    }
    return sessionIsReplayed ? session : nil
  }

  private func emitSnapshot(_ frame: ReplayFrame, body: String? = nil, session: ReplaySession) {
    emit(ReplayConstants.snapshotEvent, body: body ?? ReplayEncoder.snapshot(frame, stats: stats), at: frame.timestamp, session: session)
    last = frame
    lastSnapshot = frame.timestamp
    needsSnapshot = false
  }

  private func emitMutation(_ mutation: WireframeMutation, frame: ReplayFrame, touches: [ReplayTouch], session: ReplaySession) {
    emit(ReplayConstants.mutationEvent, body: mutationBody(mutation, frame: frame, touches: touches), at: frame.timestamp,
         session: session)
  }

  private func mutationBody(_ mutation: WireframeMutation, frame: ReplayFrame, touches: [ReplayTouch]) -> String {
    let screen: String?? = last?.screen == frame.screen ? nil : .some(frame.screen)
    return ReplayEncoder.mutation(mutation, timestamp: frame.timestamp, screen: screen, viewport: nil, touches: touches,
                                  stats: stats)
  }

  private func emit(_ eventName: String, body: String, at timestamp: Date, session: ReplaySession) {
    logger.logRecordBuilder()
      .setEventName(eventName)
      .setTimestamp(timestamp)
      .setBody(.string(body))
      .setAttributes([
        SemanticConventions.Session.id.rawValue: .string(session.id),
        ReplayConstants.formatAttribute: .string(ReplayConstants.format),
        ReplayConstants.versionAttribute: .int(ReplayEncoder.version),
        ReplayConstants.sequenceAttribute: .int(sequence),
      ])
      .emit()
    sequence += 1
  }
}
