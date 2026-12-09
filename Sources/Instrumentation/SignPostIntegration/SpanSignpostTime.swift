/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import os
import OpenTelemetrySdk

/// Signpost timestamps in `mach_continuous_time` ticks, the clock that the
/// `signpost.description:begin_time` and `end_time` format arguments take.
/// Passing the span's own times through them makes an interval begin and end
/// when its span does, even when the span was given an explicit start time.
enum SpanSignpostTime {
  static let beginFormat: StaticString = "%{public}@%{public, signpost.description:begin_time}llu"
  static let endFormat: StaticString = "%{public, signpost.description:end_time}llu"

  static let ticksPerSecond: Double = {
    var timebase = mach_timebase_info_data_t()
    mach_timebase_info(&timebase)
    return 1_000_000_000 * Double(timebase.denom) / Double(timebase.numer)
  }()

  /// The tick at which a span that is starting now began.
  static func beginTicks(of span: ReadableSpan) -> UInt64 {
    ticks(offsetBy: -span.latency, from: mach_continuous_time())
  }

  /// The tick at which an ending span ended, given the tick at which it began.
  static func endTicks(of span: ReadableSpan, beginTicks: UInt64) -> UInt64 {
    ticks(offsetBy: span.latency, from: beginTicks)
  }

  static func ticks(offsetBy seconds: TimeInterval, from origin: UInt64) -> UInt64 {
    let limit = Double(Int64.max / 2)
    let offset = Int64(max(-limit, min(limit, (seconds * ticksPerSecond).rounded())))
    if offset >= 0 {
      let (sum, overflow) = origin.addingReportingOverflow(UInt64(offset))
      return overflow ? .max : sum
    }
    let (difference, overflow) = origin.subtractingReportingOverflow(UInt64(-offset))
    return overflow ? 0 : difference
  }
}
