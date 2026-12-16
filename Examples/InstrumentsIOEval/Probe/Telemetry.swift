/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(CoreDataInstrumentation)
  import CoreDataInstrumentation
#endif
import Foundation
import MincoreLaunchInstrumentation
import OpenTelemetryApi
import OpenTelemetryProtocolExporterCommon
import OpenTelemetrySdk
import URLSessionInstrumentation

/// Writes each ended span as one JSON line to Documents/spans.jsonl, so the scorer reads it from the app container
/// on a simulator or a device without a collector, and counts the bytes the same spans take as OTLP protobuf.
final class FileSpanExporter: SpanExporter, @unchecked Sendable {
  private let handle: FileHandle
  private let lock = NSLock()
  private(set) var otlpBytes = 0
  private(set) var spanCount = 0

  init() {
    let url = Telemetry.documents.appendingPathComponent("spans.jsonl")
    try? FileManager.default.removeItem(at: url)
    FileManager.default.createFile(atPath: url.path, contents: nil)
    handle = try! FileHandle(forWritingTo: url)
  }

  func export(spans: [SpanData], explicitTimeout: TimeInterval?) -> SpanExporterResultCode {
    let request = Opentelemetry_Proto_Collector_Trace_V1_ExportTraceServiceRequest.with {
      $0.resourceSpans = SpanAdapter.toProtoResourceSpans(spanDataList: spans)
    }
    let bytes = (try? request.serializedData().count) ?? 0
    lock.withLock {
      otlpBytes += bytes
      spanCount += spans.count
      for span in spans {
        var attributes: [String: String] = [:]
        for (key, value) in span.attributes {
          attributes[key] = value.description
        }
        let object: [String: Any] = [
          "name": span.name, "scope": span.instrumentationScope.name,
          "start_ns": UInt64(span.startTime.timeIntervalSince1970 * 1e9),
          "end_ns": UInt64(span.endTime.timeIntervalSince1970 * 1e9),
          "status": "\(span.status)", "attributes": attributes,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: object) {
          handle.write(data)
          handle.write(Data([10]))
        }
      }
    }
    return .success
  }

  func flush(explicitTimeout: TimeInterval?) -> SpanExporterResultCode { .success }
  func shutdown(explicitTimeout: TimeInterval?) {}
}

enum Telemetry {
  static let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
  nonisolated(unsafe) static var exporter: FileSpanExporter?
  nonisolated(unsafe) static var provider: TracerProviderSdk?
  nonisolated(unsafe) static var urlSession: URLSessionInstrumentation?

  /// `on`, the default, installs every instrumentation the build has; `none` registers no OpenTelemetry at all.
  static var arm: String { Scenarios.setting("IOEVAL_ARM") ?? "on" }

  static func start() {
    guard arm != "none" else { return }
    let exporter = FileSpanExporter()
    let provider = TracerProviderBuilder().add(spanProcessor: SimpleSpanProcessor(spanExporter: exporter)).build()
    OpenTelemetry.registerTracerProvider(tracerProvider: provider)
    self.exporter = exporter
    self.provider = provider
    MincoreLaunchInstrumentation.install()
    urlSession = URLSessionInstrumentation(configuration: URLSessionInstrumentationConfiguration())
    #if canImport(CoreDataInstrumentation)
      CoreDataInstrumentation.install()
    #endif
  }

  static func flush() {
    provider?.forceFlush()
  }

  /// The build's instrumentation, for the scorer to check it scored the build it meant to.
  static var build: String {
    #if canImport(CoreDataInstrumentation)
      return "branch"
    #else
      return "base"
    #endif
  }
}
