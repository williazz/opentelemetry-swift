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
    let recorder = recorder(SessionReplayConfig(recordsTouches: true))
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
    recorder.countWalk(mainThreadMicros: 500)
    recorder.record(frame([shape(1, 0, 0, 390, 800)], at: 1))

    XCTAssertEqual(try logs.body(0)["st"] as? [Int], [2, 2000, 1200, 0])
    XCTAssertEqual(try logs.body(1)["st"] as? [Int], [3, 2500, 500, 0])
  }

  func testDeferredTurnsCountInMainThreadTimeAndReportTheirLongestPerRecord() throws {
    let recorder = recorder()
    recorder.countWalk(mainThreadMicros: 1000)
    recorder.countDeferredWork(mainThreadMicros: 9000, slowestMicros: 6000)

    recorder.record(frame([shape(1, 0, 0, 390, 844)]))
    recorder.countWalk(mainThreadMicros: 700)
    recorder.record(frame([shape(1, 0, 0, 390, 800)], at: 1))

    XCTAssertEqual(try logs.body(0)["st"] as? [Int], [1, 10000, 1000, 6000])
    XCTAssertEqual(try logs.body(1)["st"] as? [Int], [2, 10700, 700, 0])
  }

  func testSnapshotsAndMutationsCarryTheAnnouncedScreenNameAndResourcesDoNot() {
    let recorder = recorder(SessionReplayConfig(privacy: ReplayPrivacy(images: .content)))
    let resource = ReplayResource(id: "img1", mimeType: "image/png", width: 1, height: 1, data: Data([0]))
    var image = Wireframe(id: 9, kind: .image, frame: ReplayRect(x: 0, y: 0, width: 40, height: 40))
    image.imageId = "img1"

    recorder.record(frame([image]), resources: [resource], screenName: "Settings")
    image.frame.y = 10
    recorder.record(frame([image], at: 1), screenName: "Settings")

    let key = SemanticConventions.App.screenName.rawValue
    XCTAssertEqual(logs.eventNames, [ReplayConstants.resourceEvent, ReplayConstants.snapshotEvent, ReplayConstants.mutationEvent])
    XCTAssertEqual(logs.records.map { $0.attributes[key] }, [nil, .string("Settings"), .string("Settings")])
  }

  func testRecordsOmitTheScreenNameWhenNoneWasAnnounced() {
    let recorder = recorder()

    recorder.record(frame([shape(1, 0, 0, 390, 844)]))

    XCTAssertNil(logs.records[0].attributes[SemanticConventions.App.screenName.rawValue])
  }

  func testATapOnAnIdentifiedViewIsAWidgetClick() {
    let recorder = recorder(SessionReplayConfig(recordsTouches: true))
    let at = Date(timeIntervalSince1970: 1_700_000_002)

    recorder.click(ReplayClick(timestamp: at, x: 330, y: 1269, widgetId: "submit"), screenName: "Checkout")

    XCTAssertEqual(logs.eventNames, [ReplayConstants.widgetClickEvent])
    let record = logs.records[0]
    XCTAssertEqual(record.timestamp, at)
    XCTAssertEqual(record.attributes[SemanticConventions.App.widgetId.rawValue], .string("submit"))
    XCTAssertEqual(record.attributes[SemanticConventions.App.screenCoordinateX.rawValue], .int(330))
    XCTAssertEqual(record.attributes[SemanticConventions.App.screenCoordinateY.rawValue], .int(1269))
    XCTAssertEqual(record.attributes[SemanticConventions.App.screenName.rawValue], .string("Checkout"))
    XCTAssertEqual(record.attributes[SemanticConventions.Session.id.rawValue], .string("session-a"))
    XCTAssertNil(record.attributes[ReplayConstants.sequenceAttribute])
  }

  func testATapElsewhereIsAScreenClickThatLeavesTheReplaySequenceAlone() {
    let recorder = recorder(SessionReplayConfig(recordsTouches: true))

    recorder.click(ReplayClick(timestamp: Date(timeIntervalSince1970: 1_700_000_001), x: 12, y: 99, widgetId: nil), screenName: nil)
    recorder.record(frame([shape(1, 0, 0, 390, 844)]))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.screenClickEvent, ReplayConstants.snapshotEvent])
    XCTAssertNil(logs.records[0].attributes[SemanticConventions.App.widgetId.rawValue])
    XCTAssertNil(logs.records[0].attributes[SemanticConventions.App.screenName.rawValue])
    XCTAssertEqual(logs.records[1].attributes[ReplayConstants.sequenceAttribute], .int(0))
  }

  func testTouchesAndClicksAreOffByDefault() {
    let recorder = recorder()
    recorder.record(frame([shape(1, 0, 0, 390, 844)]))
    recorder.addTouches([ReplayTouch(timestamp: Date(timeIntervalSince1970: 1_700_000_001), phase: .down, x: 5, y: 6)])

    recorder.flushTouches(at: Date(timeIntervalSince1970: 1_700_000_001.2))
    recorder.click(ReplayClick(timestamp: Date(), x: 1, y: 1, widgetId: nil), screenName: nil)

    XCTAssertFalse(SessionReplayConfig().recordsTouches)
    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent])
  }

  func testNoClicksAreEmittedWhenTouchesAreOff() {
    let recorder = recorder(SessionReplayConfig(recordsTouches: false))

    recorder.click(ReplayClick(timestamp: Date(), x: 1, y: 1, widgetId: nil), screenName: nil)

    XCTAssertTrue(logs.records.isEmpty)
  }

  func testNoClicksAreEmittedForAnUnreplayedSession() {
    box.session = ReplaySession(id: "session-b", isSampled: false)
    let recorder = recorder(SessionReplayConfig(recordsTouches: true))

    recorder.click(ReplayClick(timestamp: Date(), x: 1, y: 1, widgetId: nil), screenName: nil)

    XCTAssertTrue(logs.records.isEmpty)
  }

  private func moving(_ wireframes: [Wireframe], at seconds: TimeInterval, animation: ReplayAnimation? = nil,
                      scrollY: Double? = nil) -> ReplayFrame {
    var result = frame(wireframes, at: seconds)
    if let animation { result.animations = [(range: ReplayRange(first: 2, last: 3), animation: animation)] }
    if let scrollY { result.scrolls = [(range: ReplayRange(first: 2, last: 3), scroll: ReplayScroll(containerId: 7, x: 0, y: scrollY))] }
    return result
  }

  func testAnAnimationIsDeclaredOnceAndRepeatedInSnapshots() throws {
    let recorder = recorder(SessionReplayConfig(fullSnapshotInterval: 1))
    let begin = Date(timeIntervalSince1970: 1_700_000_000.5)
    let push = ReplayAnimation(keyPath: .position, begin: begin, duration: 3, from: [390, 0], to: [0, 0],
                               timing: [0.25, 0.1, 0.25, 1])
    let wireframes = [shape(1, 0, 0, 390, 844), label(2, "A"), label(3, "B", 10, 40)]
    recorder.record(frame(wireframes))

    var moved = wireframes
    moved[1].frame.x = 200
    recorder.record(moving(moved, at: 0.6, animation: push))
    moved[1].frame.x = 100
    recorder.record(moving(moved, at: 0.8, animation: push))
    recorder.record(moving(moved, at: 2, animation: push))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.mutationEvent,
                                     ReplayConstants.mutationEvent, ReplayConstants.snapshotEvent])
    let declared = try XCTUnwrap(logs.body(1)["an"] as? [[String: Any]])
    XCTAssertEqual(declared.count, 1)
    XCTAssertEqual(declared[0]["id"] as? Int, 2)
    XCTAssertEqual(declared[0]["n"] as? Int, 3)
    XCTAssertEqual(declared[0]["kp"] as? String, "position")
    XCTAssertEqual(declared[0]["b"] as? Int, 1_700_000_000_500)
    XCTAssertEqual(declared[0]["d"] as? Int, 3000)
    XCTAssertEqual(declared[0]["from"] as? [Double], [390, 0])
    XCTAssertEqual(declared[0]["tf"] as? [Double], [0.25, 0.1, 0.25, 1])
    XCTAssertNil(try logs.body(2)["an"])
    XCTAssertEqual((try logs.body(3)["an"] as? [Any])?.count, 1)
  }

  func testCoreAnimationForeverRepeatIsSentAsForever() throws {
    let recorder = recorder(SessionReplayConfig(fullSnapshotInterval: 1))
    let begin = Date(timeIntervalSince1970: 1_700_000_000.5)
    let spinner = ReplayAnimation(keyPath: .opacity, begin: begin, duration: 1, from: [1], to: [0.2],
                                  repeatCount: Double(Float.greatestFiniteMagnitude))
    let wireframes = [shape(1, 0, 0, 390, 844), label(2, "A"), label(3, "B", 10, 40)]
    recorder.record(frame(wireframes))

    var dimmed = wireframes
    dimmed[1].opacity = 0.5
    recorder.record(moving(dimmed, at: 0.6, animation: spinner))
    recorder.record(moving(dimmed, at: 60, animation: spinner))

    XCTAssertTrue(spinner.repeatsForever)
    XCTAssertEqual(spinner.end, .distantFuture)
    let declared = try XCTUnwrap(logs.body(1)["an"] as? [[String: Any]])
    XCTAssertEqual(declared.first?["rc"] as? Int, -1)
    XCTAssertEqual((try logs.body(2)["an"] as? [[String: Any]])?.first?["rc"] as? Int, -1)
  }

  func testScrollOffsetsTravelWhenTheyChangeAndSamplesRideTheNextRecord() throws {
    let recorder = recorder()
    let wireframes = [shape(1, 0, 0, 390, 844), label(2, "A"), label(3, "B", 10, 40)]
    recorder.record(moving(wireframes, at: 0, scrollY: 0))
    recorder.addScrollSamples([
      ReplayScrollSample(containerId: 7, timestamp: Date(timeIntervalSince1970: 1_700_000_000.016), x: 0, y: 4),
      ReplayScrollSample(containerId: 7, timestamp: Date(timeIntervalSince1970: 1_700_000_000.033), x: 0, y: 9.5),
    ])

    var scrolled = wireframes
    scrolled[1].frame.y -= 9.5
    scrolled[2].frame.y -= 9.5
    recorder.record(moving(scrolled, at: 0.25, scrollY: 9.5))

    XCTAssertEqual(try logs.body(0)["sc"] as? [[Double]], [[7, 2, 3, 0, 0]])
    let mutation = try logs.body(1)
    XCTAssertEqual(mutation["sc"] as? [[Double]], [[7, 2, 3, 0, 9.5]])
    XCTAssertEqual(mutation["ss"] as? [[Double]], [[7, 1_700_000_000_016, 0, 4], [7, 1_700_000_000_033, 0, 9.5]])
  }

  func testScrollSamplesFlushWhenTheScreenDidNotChange() throws {
    let recorder = recorder()
    let wireframes = [shape(1, 0, 0, 390, 844)]
    recorder.record(frame(wireframes))
    recorder.addScrollSamples([ReplayScrollSample(containerId: 7, timestamp: Date(timeIntervalSince1970: 1_700_000_000.1), x: 0, y: 3)])

    XCTAssertFalse(recorder.record(frame(wireframes, at: 0.25)))
    recorder.flushTouches(at: Date(timeIntervalSince1970: 1_700_000_000.25))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.mutationEvent])
    XCTAssertEqual(try logs.body(1)["ss"] as? [[Double]], [[7, 1_700_000_000_100, 0, 3]])
  }
}
