/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Every pass of the main run loop over one window: how many, how long in total and at most, and
/// how their durations spread over frame-sized buckets.
struct RunLoopWindow {
  /// Upper bounds of the duration buckets, in seconds: a 120 Hz and a 60 Hz frame, two frames at
  /// 60 Hz, a tenth of a second, the hang threshold, a second and the ANR threshold. A last bucket
  /// counts the passes over 5 s.
  static let bounds: [TimeInterval] = [0.008, 0.016, 0.033, 0.1, 0.25, 1, 5]

  /// A finished window, ready to be recorded.
  struct Summary: Sendable, Equatable {
    let start: Date
    let period: TimeInterval
    let passCount: Int
    let busyTime: TimeInterval
    let maxPassDuration: TimeInterval
    /// One count per bucket of `bounds`, then the passes over the last bound.
    let bucketCounts: [Int]
  }

  private(set) var start: Date
  private(set) var startUptime: TimeInterval
  private(set) var passCount = 0
  private var busyTime: TimeInterval = 0
  private var maxPassDuration: TimeInterval = 0
  private var bucketCounts = [Int](repeating: 0, count: RunLoopWindow.bounds.count + 1)

  init(start: Date, startUptime: TimeInterval) {
    self.start = start
    self.startUptime = startUptime
  }

  mutating func add(duration: TimeInterval) {
    passCount += 1
    busyTime += duration
    maxPassDuration = max(maxPassDuration, duration)
    bucketCounts[Self.bounds.firstIndex { duration <= $0 } ?? Self.bounds.count] += 1
  }

  /// The window so far, or `nil` if it saw no pass.
  func summary(endUptime: TimeInterval) -> Summary? {
    guard passCount > 0 else {
      return nil
    }
    return Summary(start: start,
                   period: endUptime - startUptime,
                   passCount: passCount,
                   busyTime: busyTime,
                   maxPassDuration: maxPassDuration,
                   bucketCounts: bucketCounts)
  }
}
