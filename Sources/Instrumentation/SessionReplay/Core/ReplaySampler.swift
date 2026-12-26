/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Decides once per session whether to replay it, from the session identifier alone, so every
/// process that sees the same `session.id` decides the same way.
enum ReplaySampler {
  static func isSampled(sessionId: String, rate: Double) -> Bool {
    if rate >= 1 { return true }
    if rate <= 0 { return false }
    return Double(mix(fnv1a64(sessionId)) >> 11) / Double(UInt64(1) << 53) < rate
  }

  static func fnv1a64<S: Sequence>(_ bytes: S) -> UInt64 where S.Element == UInt8 {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in bytes {
      hash ^= UInt64(byte)
      hash = hash &* 0x0000_0100_0000_01b3
    }
    return hash
  }

  static func fnv1a64(_ string: String) -> UInt64 { fnv1a64(string.utf8) }

  /// The SplitMix64 finalizer, which spreads FNV's weak high bits across the whole word.
  static func mix(_ value: UInt64) -> UInt64 {
    var z = value
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
