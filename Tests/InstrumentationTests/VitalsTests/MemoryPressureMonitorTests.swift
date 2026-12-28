/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
@testable import OpenTelemetrySdk
@testable import Vitals
import XCTest

final class MemoryPressureMonitorTests: XCTestCase {
  func testAMemoryWarningIsEmittedAsAPressureEventWithFreshMemoryReadings() throws {
    let exporter = InMemoryLogRecordExporter()
    OpenTelemetry.registerLoggerProvider(loggerProvider: LoggerProviderBuilder()
      .with(processors: [SimpleLogRecordProcessor(logRecordExporter: exporter)])
      .build())
    let process = FakeProcessReader()
    process.memory = 300_000_000
    process.available = 50_000_000
    let time = Date(timeIntervalSince1970: 1_700_000_000)
    let monitor = MemoryPressureMonitor(processReader: process, now: { time })

    monitor.record(level: .warning, source: .memoryWarning)

    let records = exporter.getFinishedLogRecords()
    XCTAssertEqual(records.count, 1)
    let record = try XCTUnwrap(records.first)
    XCTAssertEqual(record.eventName, "device.memory.pressure")
    XCTAssertEqual(record.instrumentationScopeInfo.name, "io.opentelemetry.vitals")
    XCTAssertEqual(record.timestamp, time)
    XCTAssertEqual(record.severity, .warn)
    XCTAssertEqual(record.attributes, [
      "device.memory.pressure.level": .string("warning"),
      "device.memory.pressure.source": .string("memory_warning"),
      "process.memory.usage": .int(300_000_000),
      "process.memory.available": .int(50_000_000)
    ])
  }
}
