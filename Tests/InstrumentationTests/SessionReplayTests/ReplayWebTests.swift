/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import OpenTelemetryApi
@testable import SessionReplay
import XCTest

final class ReplayWebTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_700_000_000)

  private func batch(_ events: String, viewId: Int64 = 83, at seconds: TimeInterval = 0) -> ReplayWebBatch {
    ReplayWebBatch(viewId: viewId, timestamp: start.addingTimeInterval(seconds), events: events, insets: [100, 0, 34, 0])
  }

  private func recorder(_ logs: RecordedLogs, _ config: SessionReplayConfig = SessionReplayConfig()) -> ReplayRecorder {
    ReplayRecorder(config: config, logger: logs.logger, currentSession: { ReplaySession(id: "session-a", isSampled: true) })
  }

  @available(*, deprecated)
  func testWebEventsAreRecordedByDefaultAndWhenAnOldCallSiteTurnsCaptureOff() {
    var config = SessionReplayConfig(capturesWebViews: false)
    config.capturesWebViews = false
    let events = #"[{"type":4,"data":{"width":390,"height":700},"timestamp":1700000000000}]"#

    for config in [SessionReplayConfig(), config, SessionReplayConfig(privacy: ReplayPrivacy(text: .none), walksOnChange: true,
                                                                       capturesWebViews: false)] {
      let logs = RecordedLogs()
      XCTAssertTrue(recorder(logs, config).recordWeb(batch(events)))
      XCTAssertEqual(logs.eventNames, [ReplayConstants.webEvent])
    }
    XCTAssertTrue(config.capturesWebViews)
  }

  func testWebEventsCountInTheirOwnSequenceAndCarryTheirFormat() throws {
    let logs = RecordedLogs()
    let recorder = recorder(logs)
    recorder.record(frame([shape(1, 0, 0, 390, 844)]))

    XCTAssertTrue(recorder.recordWeb(batch(#"[{"type":4,"data":{"width":390,"height":700},"timestamp":1700000000000}]"#)))

    XCTAssertEqual(logs.eventNames, [ReplayConstants.snapshotEvent, ReplayConstants.webEvent])
    let attributes = logs.records[1].attributes
    XCTAssertEqual(attributes[SemanticConventions.Session.id.rawValue], .string("session-a"))
    XCTAssertEqual(attributes[ReplayConstants.formatAttribute], .string("rrweb"))
    XCTAssertEqual(attributes[ReplayConstants.versionAttribute], .int(1))
    XCTAssertEqual(attributes[ReplayConstants.sequenceAttribute], .int(0))
    recorder.record(frame([shape(1, 0, 0, 390, 400)], at: 1))
    XCTAssertEqual(logs.records[2].attributes[ReplayConstants.sequenceAttribute], .int(1))
    XCTAssertNil(attributes[SemanticConventions.App.screenName.rawValue])
    XCTAssertEqual(logs.records[1].timestamp, start)
    let body = try logs.body(1)
    XCTAssertEqual(body["wv"] as? Int, 83)
    XCTAssertEqual(body["ts"] as? Int, 1_700_000_000_000)
    XCTAssertEqual(body["in"] as? [Int], [100, 0, 34, 0])
    XCTAssertEqual((body["ev"] as? [[String: Any]])?.first?["type"] as? Int, 4)
  }

  func testWebEventsAreDroppedWhenTheSessionIsNotReplayed() {
    let logs = RecordedLogs()
    let unsampled = ReplayRecorder(config: SessionReplayConfig(), logger: logs.logger,
                                   currentSession: { ReplaySession(id: "session-b", isSampled: false) })
    XCTAssertFalse(unsampled.recordWeb(batch("[]")))
    XCTAssertTrue(logs.records.isEmpty)
  }

  func testALargeBatchTravelsAsConsecutiveChunksThatRejoin() throws {
    let logs = RecordedLogs()
    let recorder = recorder(logs)
    let text = String(repeating: "é\"\\ ", count: 60000)
    let events = #"[{"type":2,"data":{"t":""# + text + #""},"timestamp":1700000000000}]"#

    recorder.recordWeb(batch(events))

    XCTAssertEqual(logs.records.count, 3)
    var joined = ""
    for index in logs.records.indices {
      XCTAssertEqual(logs.records[index].attributes[ReplayConstants.sequenceAttribute], .int(index))
      let body = try logs.body(index)
      XCTAssertEqual(body["ck"] as? [Int], [index, 3])
      XCTAssertEqual(body["wv"] as? Int, 83)
      joined += try XCTUnwrap(body["ep"] as? String)
    }
    XCTAssertEqual(joined, events)
    for record in logs.records {
      guard case let .string(text)? = record.body else { return XCTFail("no body") }
      XCTAssertLessThanOrEqual(text.utf8.count, 2 * ReplayWebEncoder.maximumBodyBytes)
    }
  }

  func testChunksNeverSplitACharacter() {
    let text = String(repeating: "a😀é", count: 1000)
    let parts = ReplayWebEncoder.chunks(of: text, maximumBytes: 7)
    XCTAssertEqual(parts.joined(), text)
    XCTAssertTrue(parts.allSatisfy { $0.utf8.count <= 7 && !$0.isEmpty })
  }

  func testAMalformedBatchIsDropped() {
    XCTAssertTrue(ReplayWebEncoder.bodies(batch("{not an array")).isEmpty)
  }

  func testTheBudgetDropsPastTwiceTheCapAndReportsTheDropInTheNextBody() throws {
    let logs = RecordedLogs()
    let recorder = recorder(logs, SessionReplayConfig(webViewBytesPerMinute: 10000))
    let event = #"[{"type":3,"timestamp":1,"data":{"p":""# + String(repeating: "x", count: 9000) + #""}}]"#

    recorder.recordWeb(batch(event), receivedAt: start)
    recorder.recordWeb(batch(event, at: 1), receivedAt: start.addingTimeInterval(1))
    recorder.recordWeb(batch(event, at: 2), receivedAt: start.addingTimeInterval(2))
    recorder.recordWeb(batch(event, at: 3), receivedAt: start.addingTimeInterval(3))
    recorder.recordWeb(batch(event, at: 61), receivedAt: start.addingTimeInterval(61))

    XCTAssertEqual(logs.records.count, 4)
    XCTAssertNil(try logs.body(2)["dr"])
    XCTAssertEqual(try logs.body(3)["dr"] as? [Int], [1, event.utf8.count])
  }

  func testTheBudgetRefillsWithinTheMinute() {
    var budget = ReplayWebBudget(bytesPerMinute: 120)
    XCTAssertTrue(budget.admit(viewId: 1, bytes: 120, at: start))
    XCTAssertFalse(budget.admit(viewId: 1, bytes: 60, at: start))
    XCTAssertTrue(budget.admit(viewId: 1, bytes: 60, at: start.addingTimeInterval(10)))
    XCTAssertEqual(budget.takeDropped(viewId: 1)?.bytes, 60)
  }

  func testAnOverdrawnBudgetDropsUntilTheRefillRepaysIt() {
    var budget = ReplayWebBudget(bytesPerMinute: 120)
    XCTAssertTrue(budget.admit(viewId: 1, bytes: 100, at: start))
    XCTAssertTrue(budget.admit(viewId: 1, bytes: 140, at: start))
    XCTAssertFalse(budget.admit(viewId: 1, bytes: 1, at: start.addingTimeInterval(59)))
    XCTAssertTrue(budget.admit(viewId: 1, bytes: 1, at: start.addingTimeInterval(61)))
  }

  func testOtherWebViewsKeepTheirOwnBudget() {
    var budget = ReplayWebBudget(bytesPerMinute: 100)
    XCTAssertTrue(budget.admit(viewId: 1, bytes: 500, at: start))
    XCTAssertFalse(budget.admit(viewId: 1, bytes: 1, at: start))
    XCTAssertTrue(budget.admit(viewId: 2, bytes: 50, at: start))
    XCTAssertEqual(budget.takeDropped(viewId: 1)?.batches, 1)
    XCTAssertNil(budget.takeDropped(viewId: 2))
  }

  func testAssetLogAppendsEachAssetOnceAsOneCustomEvent() throws {
    var log = ReplayWebAssetLog()
    let origin = "zim://F215C060/"
    let icon = ["_assets_/a/icon.svg", String(repeating: "a", count: 64), "image/svg+xml"]
    let photo = ["_assets_/b/photo.webp", String(repeating: "b", count: 64), "image/webp"]

    let first = log.appending([icon, photo], origin: origin, timestampMs: 1_700_000_000_500,
                              to: #"[{"type":3,"timestamp":1700000000400}]"#)
    let second = log.appending([icon], origin: origin, timestampMs: 1_700_000_001_000, to: "[]")
    let third = log.appending([icon, ["_assets_/c/new.png", String(repeating: "c", count: 64), "image/png"]],
                              origin: origin, timestampMs: 1_700_000_002_000, to: "[]")

    let events = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(first.utf8)) as? [[String: Any]])
    XCTAssertEqual(events.count, 2)
    XCTAssertEqual(events[1]["timestamp"] as? Int, 1_700_000_000_500)
    let data = try XCTUnwrap(events[1]["data"] as? [String: Any])
    XCTAssertEqual(data["tag"] as? String, "otel.asset")
    let payload = try XCTUnwrap(data["payload"] as? [String: Any])
    XCTAssertEqual(payload["o"] as? String, origin)
    XCTAssertEqual(payload["a"] as? [[String]], [icon, photo])
    XCTAssertEqual(second, "[]")
    let added = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(third.utf8)) as? [[String: Any]])
    let addedAssets = ((added[0]["data"] as? [String: Any])?["payload"] as? [String: Any])?["a"] as? [[String]]
    XCTAssertEqual(addedAssets?.map { $0[0] }, ["_assets_/c/new.png"])
  }
}
