//
// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0
//

import Foundation
import XCTest
@testable import OpenTelemetrySdk
import OpenTelemetryApi

final class MockMetricExporter: MetricExporter, @unchecked Sendable {
  public var exportData: [MetricData] = .init()

  func export(metrics: [OpenTelemetrySdk.MetricData]) -> OpenTelemetrySdk.ExportResult {
    exportData = metrics
    return .success
  }

  func flush() -> OpenTelemetrySdk.ExportResult {
    .success
  }

  func shutdown() -> OpenTelemetrySdk.ExportResult {
    .success
  }

  func getAggregationTemporality(for instrument: OpenTelemetrySdk.InstrumentType) -> OpenTelemetrySdk.AggregationTemporality {
    .delta
  }
}

class MeterProviderTests: XCTestCase {
  func testStableMeterSdk() {
    let mockExporter = WaitingMetricExporter(numberToWaitFor: 3, aggregationTemporality: .delta)
    let stableMeterProvider = MeterProviderSdk.builder().registerMetricReader(reader: PeriodicMetricReaderSdk(exporter: mockExporter, exportInterval: 5.0)).registerView(selector: InstrumentSelectorBuilder().build(), view: View.builder().build()).build()
    let meterSdk = stableMeterProvider.meterBuilder(name: "myMeter").build()

    let counter = meterSdk.counterBuilder(name: "counter").build()

    var _ = meterSdk.gaugeBuilder(name: "observable_gauge").buildWithCallback { measurement in
      measurement.record(value: 1.0)
    }
    let histogram = meterSdk.histogramBuilder(name: "histogram").build()
    let upDown = meterSdk.upDownCounterBuilder(name: "upDown").build()

    let doubleGauge = meterSdk.gaugeBuilder(name: "double_gauge").build()
    doubleGauge.record(value: 5.0)

    let longGauge = meterSdk.gaugeBuilder(name: "long_gauge").ofLongs().build()
    longGauge.record(value: 10)

    counter.add(value: 1)
    histogram.record(value: 2.0)
    upDown.add(value: 100)

    let metrics = mockExporter.waitForExport()

    XCTAssertTrue(metrics.contains(where: { metric in
      metric.name == "counter" && (metric.data.points[0] as! LongPointData).value == 1
    }))
    XCTAssertTrue(metrics.contains(where: { metric in
      metric.name == "observable_gauge" && (metric.data.points[0] as! DoublePointData).value == 1.0
    }))
    XCTAssertTrue(metrics.contains(where: { metric in
      metric.name == "double_gauge" && (metric.data.points[0] as! DoublePointData).value == 5.0
    }))
    XCTAssertTrue(metrics.contains(where: { metric in
      metric.name == "long_gauge" && (metric.data.points[0] as! LongPointData).value == 10
    }))
    XCTAssertTrue(metrics.contains(where: { metric in
      metric.name == "histogram" && (metric.getHistogramData()[0].min == 2.0 && metric.getHistogramData()[0].max == 2.0)
    }))
    XCTAssertTrue(metrics.contains(where: { metric in
      metric.name == "upDown" && (metric.data.points[0] as! LongPointData).value == 100
    }))
  }

  func testObservableLongInstrumentsExportTheValueTheCallbackRecords() {
    let exporter = MockMetricExporter()
    let reader = PeriodicMetricReaderSdk(exporter: exporter, exportInterval: 60)
    let provider = MeterProviderSdk.builder()
      .registerMetricReader(reader: reader)
      .registerView(selector: InstrumentSelectorBuilder().build(), view: View.builder().build())
      .build()
    let meter = provider.meterBuilder(name: "myMeter").build()
    _ = meter.counterBuilder(name: "observable_counter").buildWithCallback { $0.record(value: 7) }
    _ = meter.upDownCounterBuilder(name: "observable_up_down").buildWithCallback { $0.record(value: 8) }
    _ = meter.gaugeBuilder(name: "observable_long_gauge").ofLongs().buildWithCallback { $0.record(value: 9) }

    XCTAssertEqual(provider.forceFlush(), .success)

    let values = Dictionary(uniqueKeysWithValues: exporter.exportData.map { metric in
      (metric.name, (metric.data.points.first as? LongPointData)?.value)
    })
    XCTAssertEqual(values["observable_counter"], 7)
    XCTAssertEqual(values["observable_up_down"], 8)
    XCTAssertEqual(values["observable_long_gauge"], 9)
  }

  func testInstrumentsMatchingNoViewExportWithTheDefaultAggregation() {
    let exporter = MockMetricExporter()
    let reader = PeriodicMetricReaderSdk(exporter: exporter, exportInterval: 60)
    let provider = MeterProviderSdk.builder().registerMetricReader(reader: reader).build()
    let meter = provider.meterBuilder(name: "meter").build()
    meter.counterBuilder(name: "counter").build().add(value: 3)
    let gauge = meter.gaugeBuilder(name: "gauge").buildWithCallback { $0.record(value: 2.5) }

    XCTAssertEqual(reader.forceFlush(), .success)

    XCTAssertEqual((exporter.exportData.first { $0.name == "counter" }?.data.points.first as? LongPointData)?.value, 3)
    XCTAssertEqual((exporter.exportData.first { $0.name == "gauge" }?.data.points.first as? DoublePointData)?.value, 2.5)
    gauge.close()
  }
}
