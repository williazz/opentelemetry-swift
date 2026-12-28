/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import AppHang
import Foundation
import OpenTelemetryApi
@testable import OpenTelemetrySdk
import Sessions
import XCTest

final class ANRRecorderTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_700_000_000)
  private var directory: URL!
  private var store: ANRStore!
  private var exporter: InMemoryLogRecordExporter!

  override func setUp() {
    super.setUp()
    directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    store = ANRStore(directory: directory)
    exporter = InMemoryLogRecordExporter()
    OpenTelemetry.registerLoggerProvider(loggerProvider: LoggerProviderBuilder()
      .with(processors: [SimpleLogRecordProcessor(logRecordExporter: exporter)])
      .build())
  }

  override func tearDown() {
    try? FileManager.default.removeItem(at: directory)
    super.tearDown()
  }

  private func makeRecorder(reader: MainThreadStackTraceReader = StubStackTraceReader(),
                            session: Session? = nil,
                            isTraced: @escaping () -> Bool = { false }) -> ANRRecorder {
    ANRRecorder(scope: AppHangInstrumentation.instrumentationScope,
                stackTraceReader: reader,
                store: store,
                currentSession: { session },
                isTraced: isTraced,
                recordsHangsWhileTraced: false)
  }

  private func anr(duration: TimeInterval = 5) -> HangDetector.ANR {
    HangDetector.ANR(start: start, startUptime: 100, duration: duration, stackTrace: nil)
  }

  private func makeSession(id: String, previousId: String?) -> Session {
    Session(id: id, expireTime: start.addingTimeInterval(1800), previousId: previousId)
  }

  func testANRIsStoredAndEmittedAsALogEvent() throws {
    let reader = StubStackTraceReader()
    let session = makeSession(id: "hung-session", previousId: "earlier-session")

    let uid = try XCTUnwrap(makeRecorder(reader: reader, session: session)
      .record(anr(duration: 5.2), stackTrace: CapturedStackTrace(addresses: [0x1000], isTruncated: false))?.uid)

    let record = try XCTUnwrap(exporter.getFinishedLogRecords().first)
    XCTAssertEqual(exporter.getFinishedLogRecords().count, 1)
    XCTAssertEqual(record.eventName, "device.anr")
    XCTAssertEqual(record.timestamp, start)
    XCTAssertEqual(record.instrumentationScopeInfo.name, "io.opentelemetry.apphang")
    XCTAssertEqual(record.attributes["exception.type"], .string("anr"))
    XCTAssertEqual(record.attributes["exception.message"], .string(reader.stackTrace.message))
    XCTAssertEqual(record.attributes["exception.stacktrace"], .string(reader.stackTrace.stacktrace))
    XCTAssertEqual(record.attributes["log.record.uid"], .string(uid))
    XCTAssertEqual(record.attributes["session.id"], .string("hung-session"))
    XCTAssertEqual(record.attributes["session.previous_id"], .string("earlier-session"))
    XCTAssertEqual(reader.durations.all, [5.2])
    XCTAssertEqual(store.load().map(\.uid), [uid])
  }

  func testANRWithoutAStackTraceIsStillReported() throws {
    _ = makeRecorder().record(anr(), stackTrace: nil)

    let record = try XCTUnwrap(exporter.getFinishedLogRecords().first)
    XCTAssertEqual(record.attributes["exception.message"], .string("Hang detected at unknown location"))
    XCTAssertEqual(record.attributes["exception.stacktrace"], .string("No stack trace captured"))
    XCTAssertNil(record.attributes["session.id"])
  }

  func testRecoveredANRIsNoLongerStored() throws {
    let recorder = makeRecorder()
    let recorded = try XCTUnwrap(recorder.record(anr(), stackTrace: nil))

    recorder.recovered(uid: recorded.uid)

    XCTAssertTrue(store.load().isEmpty)
  }

  /// The next launch reports the ANR of an app that never recovered, as the same record in the
  /// session it hung in, and only once.
  func testStoredANRIsReplayedAsTheSameRecordAndThenDeleted() throws {
    _ = makeRecorder(session: makeSession(id: "hung-session", previousId: nil)).record(anr(), stackTrace: nil)
    let live = try XCTUnwrap(exporter.getFinishedLogRecords().first)

    let nextLaunch = makeRecorder(session: makeSession(id: "next-launch-session", previousId: nil))
    nextLaunch.replayStored()
    nextLaunch.replayStored()

    let records = exporter.getFinishedLogRecords()
    XCTAssertEqual(records.count, 2)
    let replayed = try XCTUnwrap(records.last)
    XCTAssertEqual(replayed.eventName, "device.anr")
    XCTAssertEqual(replayed.timestamp, live.timestamp)
    XCTAssertEqual(replayed.observedTimestamp, live.observedTimestamp)
    XCTAssertEqual(replayed.attributes, live.attributes)
    XCTAssertEqual(replayed.attributes["session.id"], .string("hung-session"))
    XCTAssertTrue(store.load().isEmpty)
  }

  func testANRIsDroppedWhileADebuggerIsAttached() {
    XCTAssertNil(makeRecorder(isTraced: { true }).record(anr(), stackTrace: nil))

    XCTAssertTrue(exporter.getFinishedLogRecords().isEmpty)
    XCTAssertTrue(store.load().isEmpty)
  }

  func testANRIsEmittedWhenItCannotBeStored() throws {
    try Data().write(to: directory)
    defer { try? FileManager.default.removeItem(at: directory) }

    XCTAssertEqual(makeRecorder().record(anr(), stackTrace: nil)?.isStored, false)

    XCTAssertEqual(exporter.getFinishedLogRecords().count, 1)
  }

  func testUnreadableStoredFileIsDeleted() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let partial = directory.appendingPathComponent("anr-partial.json.tmp")
    try Data("{".utf8).write(to: partial)

    makeRecorder().replayStored()

    XCTAssertTrue(exporter.getFinishedLogRecords().isEmpty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
  }
}
