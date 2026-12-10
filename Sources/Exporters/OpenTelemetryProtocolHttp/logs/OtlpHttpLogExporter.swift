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

public func defaultOltpHttpLoggingEndpoint() -> URL {
  URL(string: "http://localhost:4318/v1/logs")!
}

public final class OtlpHttpLogExporter: LogRecordExporter, @unchecked Sendable {
  private let base: OtlpHttpExporterBase<ReadableLogRecord>
  private var exporterMetrics: ExporterMetrics?

  init(base: OtlpHttpExporterBase<ReadableLogRecord>) {
    self.base = base
  }

  /// A `convenience` constructor to configure the OTLP HTTP log exporter
  /// - Parameters:
  ///    - endpoint: Exporter endpoint injected as dependency
  ///    - config: Exporter configuration including type of exporter
  ///    - httpClient: Custom HTTPClient implementation
  ///    - envVarHeaders: Extra header key-values
  ///    - requeueOnFailure: Re-append failed batches to the in-memory pending queue
  public convenience init(endpoint: URL = defaultOltpHttpLoggingEndpoint(),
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
  public convenience init(endpoint: URL = defaultOltpHttpLoggingEndpoint(),
                          config: OtlpConfiguration = OtlpConfiguration(),
                          meterProvider: any MeterProvider,
                          httpClient: HTTPClient = BaseHTTPClient(),
                          envVarHeaders: [(String, String)]? = EnvVarHeaders.attributes,
                          requeueOnFailure: Bool = true) {
    self.init(endpoint: endpoint,
              config: config,
              httpClient: httpClient,
              envVarHeaders: envVarHeaders,
              requeueOnFailure: requeueOnFailure)
    exporterMetrics = ExporterMetrics(type: "log",
                                      meterProvider: meterProvider,
                                      exporterName: "otlp",
                                      transportName: config.exportAsJson
                                        ? ExporterMetrics.TransporterType.httpJson
                                        : ExporterMetrics.TransporterType.grpc)
  }

  public func export(logRecords: [OpenTelemetrySdk.ReadableLogRecord],
                     explicitTimeout: TimeInterval? = nil) -> OpenTelemetrySdk.ExportResult {
    let sendingLogRecords = base.drainPending(adding: logRecords)

    let body =
      Opentelemetry_Proto_Collector_Logs_V1_ExportLogsServiceRequest.with { request in
        request.resourceLogs = LogRecordAdapter.toProtoResourceRecordLog(
          logRecordList: sendingLogRecords)
      }

    let request = base.createRequest(body: body, endpoint: base.endpoint)
    exporterMetrics?.addSeen(value: sendingLogRecords.count)
    let timeout = min(explicitTimeout ?? TimeInterval.greatestFiniteMagnitude, base.config.timeout)
    switch base.send(request, timeout: timeout) {
    case .success:
      exporterMetrics?.addSuccess(value: sendingLogRecords.count)
      return .success
    case let .failure(error, retryable):
      exporterMetrics?.addFailed(value: sendingLogRecords.count)
      if retryable {
        base.requeue(sendingLogRecords)
      }
      OpenTelemetry.instance.feedbackHandler?("\(error)")
      return .failure
    }
  }

  public func forceFlush(explicitTimeout: TimeInterval? = nil) -> ExportResult {
    flush(explicitTimeout: explicitTimeout)
  }

  public func flush(explicitTimeout: TimeInterval? = nil) -> ExportResult {
    let pendingLogRecords = base.snapshotPending()
    guard !pendingLogRecords.isEmpty else {
      return .success
    }
    let sentCount = pendingLogRecords.count
    let body =
      Opentelemetry_Proto_Collector_Logs_V1_ExportLogsServiceRequest.with { request in
        request.resourceLogs = LogRecordAdapter.toProtoResourceRecordLog(
          logRecordList: pendingLogRecords)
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
