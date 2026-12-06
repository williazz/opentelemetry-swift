/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// The main thread's busy time over the last `period`, kept in a ring of buckets.
///
/// Each bucket holds the busy time and the passes that fell in one tenth of the period. Adding a
/// pass empties the buckets that have aged out, then splits the pass across the buckets it spans,
/// so the cost per pass is bounded by the bucket count and nothing is allocated after `init`. The
/// window is the current bucket and the nine before it, so it covers between nine and ten tenths
/// of `period`: the price of not keeping every pass, which a scrolling app ends hundreds of a
/// second.
struct BusyWindow {
  private static let bucketCount = 10

  private let bucketWidth: TimeInterval
  private var busyTimes: [TimeInterval]
  private var passCounts: [Int]
  private var newestBucket = 0

  init(period: TimeInterval) {
    bucketWidth = period / Double(Self.bucketCount)
    busyTimes = Array(repeating: 0, count: Self.bucketCount)
    passCounts = Array(repeating: 0, count: Self.bucketCount)
  }

  var busyTime: TimeInterval {
    busyTimes.reduce(0, +)
  }

  var passCount: Int {
    passCounts.reduce(0, +)
  }

  /// Adds one pass of the run loop, timed on the monotonic clock.
  mutating func add(from start: TimeInterval, to end: TimeInterval) {
    let endBucket = bucket(at: end)
    if endBucket > newestBucket {
      for index in max(newestBucket + 1, endBucket - Self.bucketCount + 1) ... endBucket {
        busyTimes[slot(index)] = 0
        passCounts[slot(index)] = 0
      }
      newestBucket = endBucket
    }
    let oldestBucket = newestBucket - Self.bucketCount + 1
    for index in max(bucket(at: start), oldestBucket) ... endBucket {
      let overlap = min(end, Double(index + 1) * bucketWidth) - max(start, Double(index) * bucketWidth)
      busyTimes[slot(index)] += max(0, overlap)
    }
    passCounts[slot(endBucket)] += 1
  }

  mutating func clear() {
    for index in busyTimes.indices {
      busyTimes[index] = 0
      passCounts[index] = 0
    }
  }

  private func bucket(at uptime: TimeInterval) -> Int {
    Int((uptime / bucketWidth).rounded(.down))
  }

  private func slot(_ bucket: Int) -> Int {
    bucket % Self.bucketCount
  }
}
