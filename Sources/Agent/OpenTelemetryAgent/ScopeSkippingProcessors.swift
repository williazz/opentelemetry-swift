/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
import OpenTelemetrySdk

/// Passes spans to `processor` unless their scope is one of `skippedScopes`.
final class ScopeSkippingSpanProcessor: SpanProcessor {
  private var processor: SpanProcessor
  private let skippedScopes: Set<String>

  init(_ processor: SpanProcessor, skipping skippedScopes: Set<String>) {
    self.processor = processor
    self.skippedScopes = skippedScopes
  }

  var isStartRequired: Bool { processor.isStartRequired }
  var isEndRequired: Bool { processor.isEndRequired }

  func onStart(parentContext: SpanContext?, span: ReadableSpan) {
    guard !skippedScopes.contains(span.instrumentationScopeInfo.name) else { return }
    processor.onStart(parentContext: parentContext, span: span)
  }

  func onEnd(span: ReadableSpan) {
    guard !skippedScopes.contains(span.instrumentationScopeInfo.name) else { return }
    processor.onEnd(span: span)
  }

  func shutdown(explicitTimeout: TimeInterval?) {
    processor.shutdown(explicitTimeout: explicitTimeout)
  }

  func forceFlush(timeout: TimeInterval?) {
    processor.forceFlush(timeout: timeout)
  }
}

/// Sends log records whose scope is one of `skippedScopes` straight to `nextProcessor`, and the
/// rest through `processor`, which forwards them to `nextProcessor` itself.
final class ScopeSkippingLogRecordProcessor: LogRecordProcessor {
  private let processor: LogRecordProcessor
  private let skippedScopes: Set<String>
  private let nextProcessor: LogRecordProcessor

  init(_ processor: LogRecordProcessor, skipping skippedScopes: Set<String>, nextProcessor: LogRecordProcessor) {
    self.processor = processor
    self.skippedScopes = skippedScopes
    self.nextProcessor = nextProcessor
  }

  func onEmit(logRecord: ReadableLogRecord) {
    let isSkipped = skippedScopes.contains(logRecord.instrumentationScopeInfo.name)
    (isSkipped ? nextProcessor : processor).onEmit(logRecord: logRecord)
  }

  func shutdown(explicitTimeout: TimeInterval?) -> ExportResult {
    processor.shutdown(explicitTimeout: explicitTimeout)
  }

  func forceFlush(explicitTimeout: TimeInterval?) -> ExportResult {
    processor.forceFlush(explicitTimeout: explicitTimeout)
  }
}
