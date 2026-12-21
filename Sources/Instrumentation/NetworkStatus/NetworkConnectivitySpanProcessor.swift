/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if !os(watchOS)

  import Foundation
  import OpenTelemetryApi
  import OpenTelemetrySdk

  /// Adds the current network connection to every span as it starts. An attribute the span already carries is left
  /// alone, and the connection is left off whole when it would pass the span's attribute limit.
  ///
  /// Once one exists, the URLSession instrumentation keeps these values instead of writing its own.
  public final class NetworkConnectivitySpanProcessor: SpanProcessor {
    public let isStartRequired = true
    public let isEndRequired = false

    private let connectivity: NetworkConnectivity

    /// - Parameter connectivity: The connection source. Defaults to the shared one.
    public init(connectivity: NetworkConnectivity = .shared) {
      self.connectivity = connectivity
      NetworkConnectivity.markSpanProcessorInstalled()
    }

    public func onStart(parentContext: SpanContext?, span: ReadableSpan) {
      guard let state = connectivity.current() else { return }
      let capacity = (span as? SpanSdk).map { $0.maxNumberOfAttributes - $0.totalAttributeCount } ?? .max
      for (key, value) in Self.missing(state.attributes, from: span.getAttributes(), capacity: capacity) {
        span.setAttribute(key: key, value: value)
      }
    }

    public func onEnd(span: ReadableSpan) {}

    public func shutdown(explicitTimeout: TimeInterval?) {}

    public func forceFlush(timeout: TimeInterval?) {}

    static func missing(_ attributes: [String: AttributeValue],
                        from existing: [String: AttributeValue],
                        capacity: Int) -> [String: AttributeValue] {
      let missing = attributes.filter { existing[$0.key] == nil }
      return missing.count <= capacity ? missing : [:]
    }
  }

#endif
