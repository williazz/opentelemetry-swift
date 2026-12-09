/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import AppHang
import Foundation
import OpenTelemetryApi
@testable import OpenTelemetrySdk
import XCTest

final class JitterRecorderTests: XCTestCase {
  private let end = Date(timeIntervalSince1970: 1_700_000_000)
  private var exporter: InMemoryLogRecordExporter!

  override func setUp() {
    super.setUp()
    exporter = InMemoryLogRecordExporter()
    OpenTelemetry.registerLoggerProvider(loggerProvider: LoggerProviderBuilder()
      .with(processors: [SimpleLogRecordProcessor(logRecordExporter: exporter)])
      .build())
  }

  private func makeRecorder(isTraced: Bool = false, recordsWhileTraced: Bool = false) -> JitterRecorder {
    JitterRecorder(scope: AppHangInstrumentation.instrumentationScope,
                   isTraced: { isTraced },
                   recordsHangsWhileTraced: recordsWhileTraced)
  }

  private var jitter: HangDetector.Jitter {
    HangDetector.Jitter(end: end, busyTime: 0.54, passCount: 9, hitchTime: 0, hitchCount: 0,
                        busyRate: 0.5, hitchTimeRatio: nil, period: 1)
  }

  func testJitterIsEmittedAsALogEvent() throws {
    makeRecorder().record(jitter)

    let record = try XCTUnwrap(exporter.getFinishedLogRecords().first)
    XCTAssertEqual(exporter.getFinishedLogRecords().count, 1)
    XCTAssertEqual(record.eventName, "device.jitter")
    XCTAssertEqual(record.timestamp, end)
    XCTAssertEqual(record.instrumentationScopeInfo.name, "io.opentelemetry.apphang")
    XCTAssertEqual(record.attributes["device.jitter.busy_time"], .double(0.54))
    XCTAssertEqual(record.attributes["device.jitter.pass_count"], .int(9))
    XCTAssertEqual(record.attributes["device.jitter.busy_rate_threshold"], .double(0.5))
    XCTAssertEqual(record.attributes["device.jitter.period"], .double(1))
    XCTAssertNil(record.attributes["device.jitter.hitch_time"], "hitches aren't counted")
    XCTAssertNil(record.attributes["device.jitter.hitch_count"])
    XCTAssertNil(record.attributes["device.jitter.hitch_time_ratio_threshold"])
  }

  func testHitchesAreEmittedWhenCounted() throws {
    let hitching = HangDetector.Jitter(end: end, busyTime: 0.2, passCount: 30, hitchTime: 0.15, hitchCount: 9,
                                       busyRate: nil, hitchTimeRatio: 0.01, period: 1)

    makeRecorder().record(hitching)

    let record = try XCTUnwrap(exporter.getFinishedLogRecords().first)
    XCTAssertEqual(record.attributes["device.jitter.hitch_time"], .double(0.15))
    XCTAssertEqual(record.attributes["device.jitter.hitch_count"], .int(9))
    XCTAssertEqual(record.attributes["device.jitter.hitch_time_ratio_threshold"], .double(0.01))
    XCTAssertEqual(record.attributes["device.jitter.busy_time"], .double(0.2))
    XCTAssertNil(record.attributes["device.jitter.busy_rate_threshold"], "no busy rate was set")
  }

  func testNothingIsEmittedWhileADebuggerIsAttached() {
    makeRecorder(isTraced: true).record(jitter)

    XCTAssertTrue(exporter.getFinishedLogRecords().isEmpty)
  }

  func testJitterIsEmittedUnderADebuggerWhenConfigured() {
    makeRecorder(isTraced: true, recordsWhileTraced: true).record(jitter)

    XCTAssertEqual(exporter.getFinishedLogRecords().count, 1)
  }
}
