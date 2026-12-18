/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if !os(watchOS)

  import Foundation
  import OpenTelemetryApi

  /// How many `network.change` events `NetworkChangeInstrumentation` emits when the connection flaps.
  public struct NetworkChangeConfig: Sendable {
    /// How many changes are reported as they happen before the limit applies.
    public let burst: Int

    /// Seconds until one more change can be reported as it happens. A change that arrives sooner waits, and only the
    /// latest of those waiting is reported, once its turn comes, if the connection differs from the last report.
    public let interval: TimeInterval

    /// A burst under 1 counts as 1, and a negative or undefined interval as 0, which reports every change.
    public init(burst: Int = 5, interval: TimeInterval = 10) {
      self.burst = max(burst, 1)
      self.interval = interval > 0 ? interval : 0
    }
  }

  /// Emits a `network.change` event when the network connection changes, with the new connection and the one last
  /// reported.
  ///
  /// ```swift
  /// NetworkChangeInstrumentation.install()
  /// ```
  public final class NetworkChangeInstrumentation: @unchecked Sendable {
    public static let instrumentationScopeName = "io.opentelemetry.network-status"
    public static let eventName = "network.change"
    public static let previousConnectionType = "network.connection.previous.type"
    public static let previousConnectionSubtype = "network.connection.previous.subtype"

    private static let installLock = NSLock()
    private nonisolated(unsafe) static var installed: NetworkChangeInstrumentation?

    /// Whether `install` has run.
    package static var hasInstalled: Bool {
      installLock.withLock { installed != nil }
    }

    private let loggerProvider: LoggerProvider?
    private let lock = NSLock()
    private var limiter: NetworkChangeRateLimiter
    private let schedule: @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void
    private var lastReported: NetworkConnectionState?
    private var waiting: (state: NetworkConnectionState, time: Date)?
    private var isFlushScheduled = false

    /// Starts emitting `network.change` events for `connectivity`, once per process; later calls do nothing.
    ///
    /// - Parameters:
    ///   - connectivity: The connection source. Defaults to the shared one.
    ///   - configuration: The rate limit.
    ///   - loggerProvider: The provider to emit with. Defaults to the global one, read at each event.
    @discardableResult
    public static func install(connectivity: NetworkConnectivity = .shared,
                               configuration: NetworkChangeConfig = NetworkChangeConfig(),
                               loggerProvider: LoggerProvider? = nil) -> NetworkChangeInstrumentation {
      installLock.withLock {
        if let installed {
          return installed
        }
        let instrumentation = NetworkChangeInstrumentation(configuration: configuration, loggerProvider: loggerProvider)
        connectivity.addObserver { previous, current, time in
          instrumentation.connectionDidChange(from: previous, to: current, at: time)
        }
        installed = instrumentation
        return instrumentation
      }
    }

    init(configuration: NetworkChangeConfig,
         loggerProvider: LoggerProvider?,
         now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds },
         schedule: @escaping @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void = { delay, work in
           DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
         }) {
      limiter = NetworkChangeRateLimiter(burst: configuration.burst, interval: configuration.interval, now: now)
      self.loggerProvider = loggerProvider
      self.schedule = schedule
    }

    func connectionDidChange(from previous: NetworkConnectionState, to current: NetworkConnectionState, at time: Date) {
      let report: (NetworkConnectionState, NetworkConnectionState, Date)? = lock.withLock {
        let reported = lastReported ?? previous
        guard limiter.take() else {
          waiting = (current, time)
          lastReported = reported
          scheduleFlush()
          return nil
        }
        waiting = nil
        lastReported = current
        return (reported, current, time)
      }
      if let (reported, current, time) = report {
        emit(previous: reported, current: current, time: time)
      }
    }

    private func scheduleFlush() {
      guard !isFlushScheduled else { return }
      isFlushScheduled = true
      schedule(limiter.secondsUntilNext() + Self.flushSlack) { [weak self] in self?.flushWaiting() }
    }

    private static let flushSlack: TimeInterval = 0.001

    private func flushWaiting() {
      let report: (NetworkConnectionState, NetworkConnectionState, Date)? = lock.withLock {
        isFlushScheduled = false
        guard let waiting, let reported = lastReported else { return nil }
        guard waiting.state != reported else {
          self.waiting = nil
          return nil
        }
        guard limiter.take() else {
          scheduleFlush()
          return nil
        }
        self.waiting = nil
        lastReported = waiting.state
        return (reported, waiting.state, waiting.time)
      }
      if let (reported, current, time) = report {
        emit(previous: reported, current: current, time: time)
      }
    }

    private func emit(previous: NetworkConnectionState, current: NetworkConnectionState, time: Date) {
      var attributes = current.attributes
      attributes[Self.previousConnectionType] = .string(previous.type)
      if let subtype = previous.subtype {
        attributes[Self.previousConnectionSubtype] = .string(subtype)
      }
      (loggerProvider ?? OpenTelemetry.instance.loggerProvider)
        .get(instrumentationScopeName: Self.instrumentationScopeName)
        .logRecordBuilder()
        .setEventName(Self.eventName)
        .setTimestamp(time)
        .setAttributes(attributes)
        .emit()
    }
  }

  /// A token bucket: `burst` tokens, one more every `interval` seconds.
  struct NetworkChangeRateLimiter {
    private let burst: Double
    private let intervalNanoseconds: Double
    private let now: () -> UInt64
    private var tokens: Double
    private var updated: UInt64

    init(burst: Int, interval: TimeInterval, now: @escaping () -> UInt64) {
      self.burst = Double(burst)
      intervalNanoseconds = interval * 1e9
      self.now = now
      tokens = Double(burst)
      updated = now()
    }

    mutating func take() -> Bool {
      refill()
      guard tokens >= 1 else { return false }
      tokens -= 1
      return true
    }

    mutating func secondsUntilNext() -> TimeInterval {
      refill()
      return max(1 - tokens, 0) * intervalNanoseconds / 1e9
    }

    private mutating func refill() {
      let time = now()
      defer { updated = time }
      guard intervalNanoseconds > 0 else {
        tokens = burst
        return
      }
      tokens = min(burst, tokens + Double(time - updated) / intervalNanoseconds)
    }
  }

#endif
