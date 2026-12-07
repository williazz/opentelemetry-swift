/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
@testable import InteractionInstrumentation
import OpenTelemetryApi
@testable import OpenTelemetrySdk
import XCTest

final class TapEmitterTests: XCTestCase {
  private let tapTime = Date(timeIntervalSince1970: 1_800_000_000)
  private let widgetTap = Tap(timestamp: Date(timeIntervalSince1970: 1_800_000_000), x: 393, y: 1203,
                              widget: Widget(id: "submit_order", name: "Place order"), screenId: "Shop.CartViewController")
  private let blankTap = Tap(timestamp: Date(timeIntervalSince1970: 1_800_000_000), x: 12, y: 99,
                             widget: nil, screenId: "Shop.CartViewController")

  private func emitted(_ tap: Tap, _ configuration: InteractionConfiguration) -> [ReadableLogRecord] {
    let exporter = InMemoryLogRecordExporter()
    let provider = LoggerProviderBuilder()
      .with(processors: [SimpleLogRecordProcessor(logRecordExporter: exporter)])
      .build()
    let logger = provider.loggerBuilder(instrumentationScopeName: "test").build()
    TapEmitter(logger: logger, configuration: configuration).emit(tap)
    return exporter.getFinishedLogRecords()
  }

  func testWidgetTapByDefaultEmitsWidgetClickWithIdAndScreenOnly() throws {
    let record = try XCTUnwrap(emitted(widgetTap, InteractionConfiguration()).first)

    XCTAssertEqual(record.eventName, "app.widget.click")
    XCTAssertEqual(record.timestamp, tapTime)
    XCTAssertEqual(record.attributes, [
      "app.widget.id": .string("submit_order"),
      "app.screen.id": .string("Shop.CartViewController")
    ])
  }

  func testWidgetTapWithOptInsCarriesNameAndPixelCoordinates() throws {
    let configuration = InteractionConfiguration(capturesWidgetName: true, capturesCoordinates: true)
    let record = try XCTUnwrap(emitted(widgetTap, configuration).first)

    XCTAssertEqual(record.attributes["app.widget.name"], .string("Place order"))
    XCTAssertEqual(record.attributes["app.screen.coordinate.x"], .int(393))
    XCTAssertEqual(record.attributes["app.screen.coordinate.y"], .int(1203))
  }

  func testTapOnNoWidgetEmitsNothingByDefault() {
    XCTAssertTrue(emitted(blankTap, InteractionConfiguration()).isEmpty)
  }

  func testTapOnNoWidgetEmitsScreenClickWhenEnabled() throws {
    let record = try XCTUnwrap(emitted(blankTap, InteractionConfiguration(capturesScreenClicks: true)).first)

    XCTAssertEqual(record.eventName, "app.screen.click")
    XCTAssertEqual(record.attributes, [
      "app.screen.coordinate.x": .int(12),
      "app.screen.coordinate.y": .int(99),
      "app.screen.id": .string("Shop.CartViewController")
    ])
  }

  func testEmptyWidgetNameIsLeftOut() throws {
    var tap = widgetTap
    tap.widget?.name = ""
    let record = try XCTUnwrap(emitted(tap, InteractionConfiguration(capturesWidgetName: true)).first)

    XCTAssertNil(record.attributes["app.widget.name"])
  }
}
