/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import os
import OpenTelemetryApi
import OpenTelemetrySdk

/// A span processor that emits signpost intervals for spans.
@available(iOS 15.0, macOS 12, tvOS 15.0, watchOS 8.0, *)
public class OSSignposterIntegration: SpanProcessor {
  public let isStartRequired = true
  public let isEndRequired = true
  public let osSignposter: OSSignposter
  public let ossignposterQueue = DispatchQueue(label: "org.opentelemetry.ossignposterIntegration")
  // OSSignposter cannot set an interval's begin or end time, so the intervals go through `os_signpost`
  // on the same log.
  private let osLog: OSLog
  private var spanIdToBeginTicks: [SpanId: UInt64] = [:]

  public init() {
    osLog = OSLog(subsystem: "OpenTelemetry", category: .pointsOfInterest)
    osSignposter = OSSignposter(logHandle: osLog)
  }

  /// Creates a processor that emits signposts to the supplied log.
  public init(log: OSLog) {
    osLog = log
    osSignposter = OSSignposter(logHandle: log)
  }

  public func onStart(parentContext: SpanContext?, span: ReadableSpan) {
    let beginTicks = SpanSignpostTime.beginTicks(of: span)
    ossignposterQueue.sync {
      spanIdToBeginTicks[span.context.spanId] = beginTicks
    }
    os_signpost(.begin, log: osLog, name: "Span", signpostID: OSSignpostID(span.context.spanId.rawValue),
                SpanSignpostTime.beginFormat, span.name, beginTicks)
  }

  public func onEnd(span: ReadableSpan) {
    let beginTicks = ossignposterQueue.sync {
      spanIdToBeginTicks.removeValue(forKey: span.context.spanId)
    }
    if let beginTicks {
      os_signpost(.end, log: osLog, name: "Span", signpostID: OSSignpostID(span.context.spanId.rawValue),
                  SpanSignpostTime.endFormat, SpanSignpostTime.endTicks(of: span, beginTicks: beginTicks))
    }
  }

  public func forceFlush(timeout: TimeInterval? = nil) {}
  public func shutdown(explicitTimeout: TimeInterval?) {}
}
