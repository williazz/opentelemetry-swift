/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// The main thread's busy time and hitch time over the last `period`, kept in a ring of buckets.
///
/// Each bucket holds what fell in one tenth of the period. Adding a pass or a hitch empties the
/// buckets that have aged out, then splits the interval across the buckets it spans, so the cost
/// is bounded by the bucket count and nothing is allocated after `init`. The window is the current
/// bucket and the nine before it, so it covers between nine and ten tenths of `period`: the price
/// of not keeping every pass, which a scrolling app ends hundreds of a second.
struct JitterWindow {
  private static let bucketCount = 10

  private let bucketWidth: TimeInterval
  private var busyTimes: [TimeInterval]
  private var passCounts: [Int]
  private var hitchTimes: [TimeInterval]
  private var hitchCounts: [Int]
  private var newestBucket = 0

  init(period: TimeInterval) {
    bucketWidth = period / Double(Self.bucketCount)
    busyTimes = Array(repeating: 0, count: Self.bucketCount)
    passCounts = Array(repeating: 0, count: Self.bucketCount)
    hitchTimes = Array(repeating: 0, count: Self.bucketCount)
    hitchCounts = Array(repeating: 0, count: Self.bucketCount)
  }

  var busyTime: TimeInterval {
    busyTimes.reduce(0, +)
  }

  var passCount: Int {
    passCounts.reduce(0, +)
  }

  var hitchTime: TimeInterval {
    hitchTimes.reduce(0, +)
  }

  var hitchCount: Int {
    hitchCounts.reduce(0, +)
  }

  /// Adds one pass of the run loop, timed on the monotonic clock.
  mutating func add(from start: TimeInterval, to end: TimeInterval) {
    advance(to: end)
    spread(from: start, to: end, into: &busyTimes)
    passCounts[slot(bucket(at: end))] += 1
  }

  /// Adds one hitch: the time a frame reached the display late, ending at `end`.
  mutating func addHitch(from start: TimeInterval, to end: TimeInterval) {
    advance(to: end)
    spread(from: start, to: end, into: &hitchTimes)
    hitchCounts[slot(bucket(at: end))] += 1
  }

  mutating func clear() {
    for index in busyTimes.indices {
      busyTimes[index] = 0
      passCounts[index] = 0
      hitchTimes[index] = 0
      hitchCounts[index] = 0
    }
  }

  private mutating func advance(to end: TimeInterval) {
    let endBucket = bucket(at: end)
    guard endBucket > newestBucket else {
      return
    }
    for index in max(newestBucket + 1, endBucket - Self.bucketCount + 1) ... endBucket {
      busyTimes[slot(index)] = 0
      passCounts[slot(index)] = 0
      hitchTimes[slot(index)] = 0
      hitchCounts[slot(index)] = 0
    }
    newestBucket = endBucket
  }

  private func spread(from start: TimeInterval, to end: TimeInterval, into times: inout [TimeInterval]) {
    let oldestBucket = newestBucket - Self.bucketCount + 1
    let endBucket = bucket(at: end)
    guard endBucket >= oldestBucket else {
      return
    }
    for index in max(bucket(at: start), oldestBucket, 0) ... endBucket {
      let overlap = min(end, Double(index + 1) * bucketWidth) - max(start, Double(index) * bucketWidth)
      times[slot(index)] += max(0, overlap)
    }
  }

  private func bucket(at uptime: TimeInterval) -> Int {
    Int((uptime / bucketWidth).rounded(.down))
  }

  private func slot(_ bucket: Int) -> Int {
    bucket % Self.bucketCount
  }
}
