/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import OpenTelemetryApi
@testable import SessionReplay
import XCTest

final class ReplayRecorderTests: XCTestCase {
  private final class SessionBox: @unchecked Sendable {
    var session: ReplaySession? = ReplaySession(id: "session-a", isSampled: true)
  }

  private var logs: RecordedLogs!
  private var box: SessionBox!

  override func setUp() {
    super.setUp()
    logs = RecordedLogs()
    box = SessionBox()
  }

  private func recorder(_ config: SessionReplayConfig = SessionReplayConfig()) -> ReplayRecorder {
    let box = box!
    return ReplayRecorder(config: config, logger: logs.logger, currentSession: { box.session })
  }

  func testTheFirstFrameIsAFullSnapshotStampedWithTheSession() throws {
    let recorder = recorder()

    recorder.record(frame([shape(1, 0, 0, 390, 844)]))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent])
    let attributes = logs.records[0].attributes
    XCTAssertEqual(attributes[SemanticConventions.Session.id.rawValue], .string("session-a"))
    XCTAssertEqual(attributes[ReplayConstants.formatAttribute], .string("wireframe"))
    XCTAssertEqual(attributes[ReplayConstants.versionAttribute], .int(1))
    XCTAssertEqual(attributes[ReplayConstants.sequenceAttribute], .int(0))
    XCTAssertEqual(logs.records[0].timestamp, Date(timeIntervalSince1970: 1_700_000_000))
  }

  func testAnUnchangedFrameEmitsNothing() {
    let recorder = recorder()
    recorder.record(frame([shape(1, 0, 0, 390, 844)]))

    XCTAssertFalse(recorder.record(frame([shape(1, 0, 0, 390, 844)], at: 1)))
    XCTAssertEqual(logs.records.count, 1)
  }

  func testChangesTravelAsMutationsThatRebuildTheFrame() throws {
    let recorder = recorder(SessionReplayConfig(privacy: ReplayPrivacy(text: .none)))
    let first = [shape(1, 0, 0, 390, 844), label(2, "One"), label(3, "Two", 10, 40), label(4, "Three", 10, 70),
                 label(5, "Four", 10, 100), label(6, "Five", 10, 130)]
    var second = first
    second[1].text?.value = "Uno"
    second.remove(at: 3)
    second.append(label(7, "Six", 10, 160))

    recorder.record(frame(first))
    XCTAssertTrue(recorder.record(frame(second, at: 0.5)))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.mutationEvent])
    XCTAssertEqual(logs.records[1].attributes[ReplayConstants.sequenceAttribute], .int(1))
    let rebuilt = try WireDecoder.apply(mutation: logs.body(1), to: WireDecoder.wireframes(fromSnapshot: logs.body(0)))
    XCTAssertEqual(rebuilt, second)
  }

  func testAMostlyNewScreenIsSentAsASnapshot() {
    let recorder = recorder()
    recorder.record(frame((1 ... 10).map { label($0, "a", 0, Double($0) * 30) }))

    recorder.record(frame((11 ... 20).map { label($0, "b", 0, Double($0) * 30) }, at: 1, screen: "Detail"))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.snapshotEvent])
  }

  func testAScrollThatMovesEveryRowTravelsAsTheSmallerMutation() throws {
    let recorder = recorder()
    let rows = (1 ... 20).map { label($0, String(repeating: "headline ", count: 6), 10, Double($0) * 40) }
    recorder.record(frame(rows))

    recorder.record(frame(rows.map { row -> Wireframe in
      var moved = row
      moved.frame.y -= 15
      return moved
    }, at: 0.25))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.mutationEvent])
    XCTAssertEqual(try (logs.body(1)["up"] as? [Any])?.count, 20)
  }

  func testAFullSnapshotIsResentAfterTheInterval() {
    let recorder = recorder(SessionReplayConfig(fullSnapshotInterval: 10))
    recorder.record(frame([shape(1, 0, 0, 390, 844), label(2, "a")]))
    recorder.record(frame([shape(1, 0, 0, 390, 844), label(2, "b")], at: 5))

    recorder.record(frame([shape(1, 0, 0, 390, 844), label(2, "c")], at: 11))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.mutationEvent, ReplayConstants.snapshotEvent])
  }

  func testANewSessionStartsWithASnapshotAndSequenceZero() {
    let recorder = recorder()
    recorder.record(frame([shape(1, 0, 0, 390, 844)]))
    box.session = ReplaySession(id: "session-b", isSampled: true)

    recorder.record(frame([shape(1, 0, 0, 390, 844)], at: 1))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.snapshotEvent])
    XCTAssertEqual(logs.records[1].attributes[SemanticConventions.Session.id.rawValue], .string("session-b"))
    XCTAssertEqual(logs.records[1].attributes[ReplayConstants.sequenceAttribute], .int(0))
  }

  func testUnsampledAndMissingSessionsRecordNothing() {
    box.session = ReplaySession(id: "session-a", isSampled: false)
    let unsampled = recorder()
    unsampled.record(frame([shape(1, 0, 0, 390, 844)]))
    box.session = nil
    unsampled.record(frame([shape(1, 0, 0, 390, 844)], at: 1))
    box.session = ReplaySession(id: "session-c", isSampled: true)
    recorder(SessionReplayConfig(sampleRate: 0)).record(frame([shape(1, 0, 0, 390, 844)]))

    XCTAssertEqual(logs.records.count, 0)
  }

  func testTouchesOnAnUnchangedScreenTravelAlone() throws {
    let recorder = recorder()
    recorder.record(frame([shape(1, 0, 0, 390, 844)]))
    recorder.addTouches([ReplayTouch(timestamp: Date(timeIntervalSince1970: 1_700_000_001), phase: .down, x: 5, y: 6)])

    recorder.flushTouches(at: Date(timeIntervalSince1970: 1_700_000_001.2))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.mutationEvent])
    let body = try logs.body(1)
    XCTAssertEqual(body["tch"] as? [[Int64]], [[1_700_000_001_000, 0, 5, 6]])
    XCTAssertNil(body["add"])
  }

  func testEachImageIsSentOncePerSession() {
    let recorder = recorder(SessionReplayConfig(privacy: ReplayPrivacy(images: .content)))
    let resource = ReplayResource(id: "img1", mimeType: "image/png", width: 1, height: 1, data: Data([0]))
    var image = Wireframe(id: 9, kind: .image, frame: ReplayRect(x: 0, y: 0, width: 40, height: 40))
    image.imageId = "img1"

    recorder.record(frame([image]), resources: [resource])
    image.frame.y = 10
    recorder.record(frame([image], at: 1), resources: [resource])

    XCTAssertEqual(logs.eventNames, [ReplayConstants.resourceEvent, ReplayConstants.snapshotEvent, ReplayConstants.mutationEvent])
  }

  func testWalkStatsTravelOnEveryRecord() throws {
    let recorder = recorder()
    recorder.countWalk(mainThreadMicros: 1200)
    recorder.countWalk(mainThreadMicros: 800)

    recorder.record(frame([shape(1, 0, 0, 390, 844)]))

    XCTAssertEqual(try logs.body(0)["st"] as? [Int], [2, 2000])
  }
}
