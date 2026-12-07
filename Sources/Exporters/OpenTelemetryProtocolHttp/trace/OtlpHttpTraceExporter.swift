//
// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0
//

import Foundation
import OpenTelemetryApi
import OpenTelemetryProtocolExporterCommon
import OpenTelemetrySdk

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

public func defaultOltpHttpTracesEndpoint() -> URL {
  URL(string: "http://localhost:4318/v1/traces")!
}

public final class OtlpHttpTraceExporter: SpanExporter, @unchecked Sendable {
  private let base: OtlpHttpExporterBase<SpanData>
  private var exporterMetrics: ExporterMetrics?

  init(base: OtlpHttpExporterBase<SpanData>) {
    self.base = base
  }

  /// A `convenience` constructor to configure the OTLP HTTP trace exporter
  /// - Parameters:
  ///    - endpoint: Exporter endpoint injected as dependency
  ///    - config: Exporter configuration including type of exporter
  ///    - httpClient: Custom HTTPClient implementation
  ///    - envVarHeaders: Extra header key-values
  ///    - requeueOnFailure: Re-append failed batches to the in-memory pending queue
  public convenience init(endpoint: URL = defaultOltpHttpTracesEndpoint(),
                          config: OtlpConfiguration = OtlpConfiguration(),
                          httpClient: HTTPClient = BaseHTTPClient(),
                          envVarHeaders: [(String, String)]? = EnvVarHeaders.attributes,
                          requeueOnFailure: Bool = true) {
    self.init(base: OtlpHttpExporterBase(endpoint: endpoint,
                                         config: config,
                                         httpClient: httpClient,
                                         envVarHeaders: envVarHeaders,
                                         requeueOnFailure: requeueOnFailure))
  }

  /// A `convenience` constructor to provide support for exporter metric using`StableMeterProvider` type
  /// - Parameters:
  ///    - endpoint: Exporter endpoint injected as dependency
  ///    - config: Exporter configuration including type of exporter
  ///    - meterProvider: Injected `StableMeterProvider` for metric
  ///    - httpClient: Custom HTTPClient implementation
  ///    - envVarHeaders: Extra header key-values
  ///    - requeueOnFailure: Re-append failed batches to the in-memory pending queue
  public convenience init(endpoint: URL,
                          config: OtlpConfiguration,
                          meterProvider: any MeterProvider,
                          httpClient: HTTPClient = BaseHTTPClient(),
                          envVarHeaders: [(String, String)]? = EnvVarHeaders.attributes,
                          requeueOnFailure: Bool = true) {
    self.init(endpoint: endpoint,
              config: config,
              httpClient: httpClient,
              envVarHeaders: envVarHeaders,
              requeueOnFailure: requeueOnFailure)
    exporterMetrics = ExporterMetrics(type: "span",
                                      meterProvider: meterProvider,
                                      exporterName: "otlp",
                                      transportName: config.exportAsJson
                                        ? ExporterMetrics.TransporterType.httpJson
                                        : ExporterMetrics.TransporterType.grpc)
  }

  public func export(spans: [SpanData], explicitTimeout: TimeInterval? = nil)
    -> SpanExporterResultCode {
    let sendingSpans = base.drainPending(adding: spans)

    let body =
      Opentelemetry_Proto_Collector_Trace_V1_ExportTraceServiceRequest.with {
        $0.resourceSpans = SpanAdapter.toProtoResourceSpans(
          spanDataList: sendingSpans)
      }
    let request = base.createRequest(body: body, endpoint: base.endpoint)
    let timeout = min(explicitTimeout ?? TimeInterval.greatestFiniteMagnitude, base.config.timeout)

    exporterMetrics?.addSeen(value: sendingSpans.count)
    switch base.send(request, timeout: timeout) {
    case .success:
      exporterMetrics?.addSuccess(value: sendingSpans.count)
      return .success
    case let .failure(error, retryable):
      exporterMetrics?.addFailed(value: sendingSpans.count)
      if retryable {
        base.requeue(sendingSpans)
      }
      OpenTelemetry.instance.feedbackHandler?("\(error)")
      return .failure
    }
  }

  public func flush(explicitTimeout: TimeInterval? = nil)
    -> SpanExporterResultCode {
    let pendingSpans = base.snapshotPending()
    guard !pendingSpans.isEmpty else {
      return .success
    }
    let sentCount = pendingSpans.count
    let body =
      Opentelemetry_Proto_Collector_Trace_V1_ExportTraceServiceRequest.with {
        $0.resourceSpans = SpanAdapter.toProtoResourceSpans(
          spanDataList: pendingSpans)
      }
    let request = base.createRequest(body: body, endpoint: base.endpoint)
    let timeout = min(explicitTimeout ?? TimeInterval.greatestFiniteMagnitude, base.config.timeout)

    exporterMetrics?.addSeen(value: sentCount)
    switch base.send(request, timeout: timeout,
                     onLateSuccess: { [base] in base.dropFlushed(count: sentCount) }) {
    case .success:
      exporterMetrics?.addSuccess(value: sentCount)
      base.dropFlushed(count: sentCount)
      return .success
    case let .failure(error, retryable):
      exporterMetrics?.addFailed(value: sentCount)
      if !retryable {
        base.dropFlushed(count: sentCount)
      }
      OpenTelemetry.instance.feedbackHandler?("\(error)")
      return .failure
    }
  }

  public func shutdown(explicitTimeout: TimeInterval? = nil) {}
}
