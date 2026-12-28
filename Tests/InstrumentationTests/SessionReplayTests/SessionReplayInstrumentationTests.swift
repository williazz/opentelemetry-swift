/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import OpenTelemetryApi
@testable import SessionReplay
import Sessions
import XCTest

final class SessionReplayInstrumentationTests: XCTestCase {
  @MainActor
  private final class ScriptedSource: ReplayCaptureSource {
    var frames: [[CapturedWireframe]] = []
    var readsPending = false
    func capture() -> ReplayCapture? {
      guard !frames.isEmpty else { return nil }
      var capture = ReplayCapture(viewport: phone, screen: "Home", wireframes: frames.removeFirst())
      capture.readsPending = readsPending
      return capture
    }
  }

  private final class MemoryPersistence: SessionPersistence, @unchecked Sendable {
    private var data: Data?
    func read() -> Data? { data }
    func write(_ data: Data) -> Bool { self.data = data; return true }
    func clear() -> Bool { data = nil; return true }
  }

  private final class Ticks: @unchecked Sendable {
    var delays: [TimeInterval] = []
  }

  func testAWalkEmitsAMaskedSnapshotForTheCurrentSession() throws {
    try MainActor.assumeIsolated {
      let logs = RecordedLogs()
      let manager = try SessionManager(persistence: MemoryPersistence())
      let session = manager.getSession()
      let source = ScriptedSource()
      source.frames = [[CapturedWireframe(shape(1, 0, 0, 390, 844)), CapturedWireframe(label(2, "Ada"), textRole: .display)]]
      let ticks = Ticks()
      let replay = SessionReplayInstrumentation(source: source, loggerProvider: logs.provider, sessionManager: manager)
      let pipeline = ReplayPipeline(config: replay.config, source: source, logger: logs.logger,
                                    currentSession: { SessionReplayInstrumentation.replaySession(of: manager.peekSession()) },
                                    scheduleOnMain: { delay, _ in ticks.delays.append(delay) })

      pipeline.start()
      pipeline.walk()
      pipeline.captureQueue.sync {}

      XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent])
      XCTAssertEqual(logs.records[0].attributes[SemanticConventions.Session.id.rawValue], .string(session.id))
      let wireframes = try WireDecoder.wireframes(fromSnapshot: logs.body(0))
      XCTAssertEqual(wireframes.last?.text?.value, nil)
      XCTAssertEqual(wireframes.last?.text?.maskedLength, 3)
      XCTAssertEqual(try logs.body(0)["st"] as? [Int] == nil, false)
      XCTAssertEqual(ticks.delays.first, 0)
      XCTAssertEqual(ticks.delays.count, 2, "start schedules one walk and the walk schedules the next")
    }
  }

  private final class Clock: @unchecked Sendable {
    var now: TimeInterval = 0
  }

  func testWalksSlowToTheMaximumIntervalWhileCapturesQueueAndWaitAtSixteen() throws {
    try MainActor.assumeIsolated {
      let logs = RecordedLogs()
      let manager = try SessionManager(persistence: MemoryPersistence())
      _ = manager.getSession()
      let source = ScriptedSource()
      source.frames = (1 ... 20).map { [CapturedWireframe(shape($0, 0, 0, 390, 844))] }
      let queue = DispatchQueue(label: "test.capture")
      let clock = Clock()
      let ticks = Ticks()
      let config = SessionReplayConfig()
      let pipeline = ReplayPipeline(config: config, source: source, logger: logs.logger,
                                    currentSession: { SessionReplayInstrumentation.replaySession(of: manager.peekSession()) },
                                    captureQueue: queue, uptime: { clock.now },
                                    scheduleOnMain: { delay, _ in ticks.delays.append(delay) })
      pipeline.start()
      queue.suspend()

      pipeline.walk()
      clock.now = 0.25
      pipeline.walk()
      clock.now = 0.5
      pipeline.walk()

      XCTAssertEqual(source.frames.count, 18, "the third walk waits while two captures are pending")
      XCTAssertEqual(try XCTUnwrap(ticks.delays.last), 0.25 + config.maximumInterval - 0.5, accuracy: 1e-9,
                     "and comes back one maximum interval after the last walk")

      for walk in 1 ... 14 {
        clock.now = 0.25 + Double(walk) * (config.maximumInterval + 0.01)
        pipeline.walk()
      }
      XCTAssertEqual(source.frames.count, 4, "walks go on, one per maximum interval, until sixteen captures are pending")

      clock.now += config.maximumInterval + 0.01
      let ticksBeforeWaiting = ticks.delays.count
      pipeline.walk()
      XCTAssertEqual(source.frames.count, 4, "the walk waits once sixteen captures are pending")
      XCTAssertEqual(ticks.delays.count, ticksBeforeWaiting, "and only a finished capture brings it back")

      queue.resume()
      queue.sync {}

      XCTAssertGreaterThan(ticks.delays.count, ticksBeforeWaiting, "a finished capture resumes the waiting walk")
      XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent] + Array(repeating: ReplayConstants.mutationEvent, count: 15))
    }
  }

  func testAWalkThatLeavesReadingUnfinishedSchedulesTheNextWalkSoon() throws {
    try MainActor.assumeIsolated {
      let logs = RecordedLogs()
      let manager = try SessionManager(persistence: MemoryPersistence())
      _ = manager.getSession()
      let source = ScriptedSource()
      source.frames = [[CapturedWireframe(shape(1, 0, 0, 390, 844))], [CapturedWireframe(shape(1, 0, 0, 390, 844))]]
      let clock = Clock()
      let ticks = Ticks()
      let config = SessionReplayConfig()
      let pipeline = ReplayPipeline(config: config, source: source, logger: logs.logger,
                                    currentSession: { SessionReplayInstrumentation.replaySession(of: manager.peekSession()) },
                                    uptime: { clock.now }, scheduleOnMain: { delay, _ in ticks.delays.append(delay) })
      pipeline.start()

      pipeline.walk()
      pipeline.captureQueue.sync {}
      XCTAssertEqual(try XCTUnwrap(ticks.delays.last), config.minimumInterval, accuracy: 1e-9)

      clock.now = config.minimumInterval
      source.readsPending = true
      pipeline.walk()
      XCTAssertEqual(try XCTUnwrap(ticks.delays.last), ReplayScheduler.readFollowUp, accuracy: 1e-9)
      pipeline.captureQueue.sync {}
    }
  }

  func testAWalkAndATapCarryTheScreenNameReadOnTheMainThread() throws {
    try MainActor.assumeIsolated {
      let logs = RecordedLogs()
      let manager = try SessionManager(persistence: MemoryPersistence())
      _ = manager.getSession()
      let source = ScriptedSource()
      source.frames = [[CapturedWireframe(shape(1, 0, 0, 390, 844))]]
      let pipeline = ReplayPipeline(config: SessionReplayConfig(recordsTouches: true), source: source, logger: logs.logger,
                                    currentSession: { SessionReplayInstrumentation.replaySession(of: manager.peekSession()) },
                                    currentScreenName: { "Settings" },
                                    scheduleOnMain: { _, _ in })

      pipeline.start()
      pipeline.walk()
      pipeline.clicked(ReplayClick(timestamp: Date(), x: 600, y: 2600, widgetId: nil))
      pipeline.captureQueue.sync {}

      let key = SemanticConventions.App.screenName.rawValue
      XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.screenClickEvent])
      XCTAssertEqual(logs.records.map { $0.attributes[key] }, [.string("Settings"), .string("Settings")])
    }
  }

  func testNothingIsRecordedWithoutASession() throws {
    try MainActor.assumeIsolated {
      let logs = RecordedLogs()
      let manager = try SessionManager(persistence: MemoryPersistence())
      let source = ScriptedSource()
      source.frames = [[CapturedWireframe(shape(1, 0, 0, 390, 844))]]
      let pipeline = ReplayPipeline(config: SessionReplayConfig(), source: source, logger: logs.logger,
                                    currentSession: { SessionReplayInstrumentation.replaySession(of: manager.peekSession()) },
                                    scheduleOnMain: { _, _ in })

      pipeline.walk()
      pipeline.captureQueue.sync {}

      XCTAssertEqual(logs.records.count, 0)
    }
  }

  func testATouchStartsASessionAndIsRecorded() throws {
    try MainActor.assumeIsolated {
      let logs = RecordedLogs()
      let manager = try SessionManager(persistence: MemoryPersistence())
      let source = ScriptedSource()
      source.frames = [[CapturedWireframe(shape(1, 0, 0, 390, 844))]]
      let replay = SessionReplayInstrumentation(config: SessionReplayConfig(recordsTouches: true), source: source,
                                                loggerProvider: logs.provider, sessionManager: manager)
      replay.start()

      replay.recordTouches([ReplayTouch(timestamp: Date(), phase: .down, x: 1, y: 2)])
      replay.pipeline.captureQueue.sync {}
      replay.pipeline.walk()
      replay.pipeline.captureQueue.sync {}
      replay.stop()

      XCTAssertNotNil(manager.peekSession())
      XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.mutationEvent])
      XCTAssertNotNil(try logs.body(1)["tch"])
    }
  }

  func testStartBeginsASessionSoTheFirstWalkIsRecorded() throws {
    try MainActor.assumeIsolated {
      let logs = RecordedLogs()
      let manager = try SessionManager(persistence: MemoryPersistence())
      let source = ScriptedSource()
      source.frames = [[CapturedWireframe(shape(1, 0, 0, 390, 844))]]
      let replay = SessionReplayInstrumentation(source: source, loggerProvider: logs.provider, sessionManager: manager)

      replay.start()
      replay.pipeline.walk()
      replay.pipeline.captureQueue.sync {}
      replay.stop()

      let session = try XCTUnwrap(manager.peekSession())
      XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent])
      XCTAssertEqual(logs.records.first?.attributes[SemanticConventions.Session.id.rawValue], .string(session.id))
    }
  }

  func testResumeAfterTheSessionEndedBeginsANewSession() throws {
    try MainActor.assumeIsolated {
      let logs = RecordedLogs()
      let manager = try SessionManager(persistence: MemoryPersistence())
      let source = ScriptedSource()
      source.frames = [[CapturedWireframe(shape(1, 0, 0, 390, 844))], [CapturedWireframe(shape(2, 0, 0, 390, 844))]]
      let replay = SessionReplayInstrumentation(source: source, loggerProvider: logs.provider, sessionManager: manager)
      replay.start()
      replay.pipeline.walk()
      replay.pipeline.captureQueue.sync {}
      let first = try XCTUnwrap(manager.peekSession())
      replay.pipeline.stop()
      manager.endSession()

      replay.resume()
      replay.pipeline.walk()
      replay.pipeline.captureQueue.sync {}
      replay.stop()

      let second = try XCTUnwrap(manager.peekSession())
      XCTAssertNotEqual(second.id, first.id)
      XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.snapshotEvent])
      XCTAssertEqual(logs.records.last?.attributes[SemanticConventions.Session.id.rawValue], .string(second.id))
    }
  }
}
