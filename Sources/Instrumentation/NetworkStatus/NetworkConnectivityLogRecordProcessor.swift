/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if !os(watchOS)

  import Foundation
  import OpenTelemetryApi
  import OpenTelemetrySdk

  /// Adds the current network connection to every log record and event, then forwards it. An attribute the record
  /// already carries is left alone, and the connection is left off whole when it would pass `logLimits`.
  public final class NetworkConnectivityLogRecordProcessor: LogRecordProcessor {
    private let nextProcessor: LogRecordProcessor
    private let connectivity: NetworkConnectivity
    private let logLimits: LogLimits

    /// - Parameters:
    ///   - nextProcessor: The processor to forward to.
    ///   - connectivity: The connection source. Defaults to the shared one.
    ///   - logLimits: The limits the logger provider was built with. A record can't tell the processor
    ///     its limits, so pass them here. Defaults to the SDK's.
    public init(nextProcessor: LogRecordProcessor,
                connectivity: NetworkConnectivity = .shared,
                logLimits: LogLimits = LogLimits()) {
      self.nextProcessor = nextProcessor
      self.connectivity = connectivity
      self.logLimits = logLimits
    }

    public func onEmit(logRecord: ReadableLogRecord) {
      guard let state = connectivity.current() else {
        nextProcessor.onEmit(logRecord: logRecord)
        return
      }
      var enhancedRecord = logRecord
      let capacity = logLimits.maxAttributeCount - logRecord.attributes.count
      for (key, value) in NetworkConnectivitySpanProcessor.missing(state.attributes, from: logRecord.attributes, capacity: capacity) {
        enhancedRecord.setAttribute(key: key, value: value)
      }
      nextProcessor.onEmit(logRecord: enhancedRecord)
    }

    public func shutdown(explicitTimeout: TimeInterval?) -> ExportResult {
      nextProcessor.shutdown(explicitTimeout: explicitTimeout)
    }

    public func forceFlush(explicitTimeout: TimeInterval?) -> ExportResult {
      nextProcessor.forceFlush(explicitTimeout: explicitTimeout)
    }
  }

#endif
