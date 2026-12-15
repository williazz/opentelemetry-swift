/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Pairs each touch's lift with its touch-down and keeps the ones that stayed within the slop.
struct TapTracker<Key: Hashable> {
  let slop: Double
  private var starts: [Key: (x: Double, y: Double)] = [:]

  init(slop: Double) {
    self.slop = slop
  }

  mutating func began(_ key: Key, x: Double, y: Double) {
    starts[key] = (x, y)
  }

  /// Returns whether the touch that ended at `x`, `y` was a tap.
  mutating func ended(_ key: Key, x: Double, y: Double) -> Bool {
    guard let start = starts.removeValue(forKey: key) else { return false }
    return (x - start.x) * (x - start.x) + (y - start.y) * (y - start.y) <= slop * slop
  }

  mutating func cancelled(_ key: Key) {
    starts.removeValue(forKey: key)
  }

  var pendingCount: Int {
    starts.count
  }
}
