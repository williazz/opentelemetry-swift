/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// How an OTLP exporter retries an export that failed with a transient error.
///
/// The defaults match the OpenTelemetry Java SDK's `RetryPolicy`: up to five attempts,
/// a first backoff of one second that grows by 1.5x per retry up to five seconds, each
/// randomized by ±20% jitter. A `Retry-After` header on a throttled response replaces the
/// computed backoff. Retries never extend an export past its timeout.
///
/// See https://opentelemetry.io/docs/specs/otel/protocol/exporter/#retry
public struct OtlpRetryPolicy: Sendable, Equatable {
  public static let `default` = OtlpRetryPolicy()

  /// Total attempts per export, the first one included. At least 1.
  public let maxAttempts: Int
  /// Backoff before the first retry, in seconds.
  public let initialBackoff: TimeInterval
  /// Upper bound on the backoff before jitter, in seconds.
  public let maxBackoff: TimeInterval
  /// Factor the backoff grows by after each retry. At least 1.
  public let backoffMultiplier: Double

  public init(maxAttempts: Int = 5,
              initialBackoff: TimeInterval = 1,
              maxBackoff: TimeInterval = 5,
              backoffMultiplier: Double = 1.5) {
    self.maxAttempts = max(1, maxAttempts)
    self.initialBackoff = max(0, initialBackoff)
    self.maxBackoff = max(self.initialBackoff, maxBackoff)
    self.backoffMultiplier = max(1, backoffMultiplier)
  }

  /// The delay before the retry that follows the given failed attempt.
  /// - Parameters:
  ///   - attempt: The 1-based number of the attempt that just failed.
  ///   - jitter: A random factor in `0.8...1.2` applied to the capped backoff.
  public func backoff(afterAttempt attempt: Int, jitter: Double) -> TimeInterval {
    let exponent = Double(max(0, attempt - 1))
    let capped = min(initialBackoff * pow(backoffMultiplier, exponent), maxBackoff)
    return capped * jitter
  }
}
