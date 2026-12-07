/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if !os(watchOS) && !os(visionOS)

  import Foundation
  import os
  import OpenTelemetryApi
  import OpenTelemetrySdk

  /// A span processor that emits signpost intervals for spans.
  @available(macOS 10.14, iOS 12.0, tvOS 12.0, *)
  public class SignPostIntegration: SpanProcessor {
    public let isStartRequired = true
    public let isEndRequired = true
    public let osLog: OSLog
    private let beginTicksLock = NSLock()
    private var spanIdToBeginTicks: [SpanId: UInt64] = [:]

    public init() {
      osLog = OSLog(subsystem: "OpenTelemetry", category: .pointsOfInterest)
    }

    /// Creates a processor that emits signposts to the supplied log.
    public init(log: OSLog) {
      osLog = log
    }

    public func onStart(parentContext: SpanContext?, span: ReadableSpan) {
      let signpostID = OSSignpostID(span.context.spanId.rawValue)
      let beginTicks = SpanSignpostTime.beginTicks(of: span)
      beginTicksLock.lock()
      spanIdToBeginTicks[span.context.spanId] = beginTicks
      beginTicksLock.unlock()
      os_signpost(.begin, log: osLog, name: "Span", signpostID: signpostID,
                  SpanSignpostTime.beginFormat, span.name, beginTicks)
    }

    public func onEnd(span: ReadableSpan) {
      let signpostID = OSSignpostID(span.context.spanId.rawValue)
      beginTicksLock.lock()
      let beginTicks = spanIdToBeginTicks.removeValue(forKey: span.context.spanId)
      beginTicksLock.unlock()
      if let beginTicks {
        os_signpost(.end, log: osLog, name: "Span", signpostID: signpostID,
                    SpanSignpostTime.endFormat, SpanSignpostTime.endTicks(of: span, beginTicks: beginTicks))
      } else {
        os_signpost(.end, log: osLog, name: "Span", signpostID: signpostID)
      }
    }

    public func forceFlush(timeout: TimeInterval? = nil) {}
    public func shutdown(explicitTimeout: TimeInterval?) {}
  }

#endif
