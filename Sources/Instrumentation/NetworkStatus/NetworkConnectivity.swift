/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if !os(watchOS)

  import Foundation
  import Network
  import OpenTelemetryApi
  #if os(iOS) && !targetEnvironment(macCatalyst)
    import CoreTelephony
  #endif

  /// Tracks the device's network connection, from `NWPathMonitor` and, on iOS, `CTTelephonyNetworkInfo`, and tells
  /// observers when it changes.
  ///
  /// The connection is unknown until the first path arrives, a few milliseconds after the instance is created; that
  /// first path is not a change.
  public final class NetworkConnectivity: @unchecked Sendable {
    /// Called with the previous and the new connection, and when the change was observed.
    public typealias Observer = @Sendable (_ previous: NetworkConnectionState, _ current: NetworkConnectionState, _ time: Date) -> Void

    /// The instance the processors and `NetworkChangeInstrumentation` use by default. It starts monitoring on first use.
    public static let shared = NetworkConnectivity()

    private static let installLock = NSLock()
    private nonisolated(unsafe) static var spanProcessorInstalled = false

    private let monitor: NetworkMonitor?
    #if os(iOS) && !targetEnvironment(macCatalyst)
      private let networkStatus: NetworkStatus?
    #endif
    private let lock = NSLock()
    private let refreshLock = NSLock()
    private var state: NetworkConnectionState?
    private var observers: [Observer] = []

    public convenience init() {
      self.init(monitor: try? NetworkMonitor())
    }

    init(monitor: NetworkMonitor?) {
      self.monitor = monitor
      #if os(iOS) && !targetEnvironment(macCatalyst)
        networkStatus = monitor.map { NetworkStatus(with: $0) }
        networkStatus?.addCellularObserver { [weak self] in self?.refresh() }
      #endif
      monitor?.addPathObserver { [weak self] in self?.refresh() }
      refresh()
    }

    /// The current connection, or nil before the first path arrives.
    public func current() -> NetworkConnectionState? {
      lock.withLock { state }
    }

    /// Calls `observer` after every change, on the queue that observed it, one change at a time.
    public func addObserver(_ observer: @escaping Observer) {
      lock.withLock { observers.append(observer) }
    }

    /// Whether a `NetworkConnectivitySpanProcessor` exists, so the URLSession instrumentation keeps its values.
    static var isSpanProcessorInstalled: Bool {
      installLock.withLock { spanProcessorInstalled }
    }

    static func markSpanProcessorInstalled() {
      installLock.withLock { spanProcessorInstalled = true }
    }

    private func refresh() {
      refreshLock.withLock {
        guard let next = readState() else { return }
        update(to: next, at: Date())
      }
    }

    private func readState() -> NetworkConnectionState? {
      guard let type = monitor?.getConnectionType() else { return nil }
      #if os(iOS) && !targetEnvironment(macCatalyst)
        if type == SemanticConventions.Network.ConnectionTypeValues.cell.description, let networkStatus {
          let (subtype, carrier) = networkStatus.cellularDetails()
          return NetworkConnectionState(type: type,
                                        subtype: subtype,
                                        carrierName: carrierValue(carrier?.carrierName),
                                        carrierIcc: carrierValue(carrier?.isoCountryCode),
                                        carrierMcc: carrierValue(carrier?.mobileCountryCode),
                                        carrierMnc: carrierValue(carrier?.mobileNetworkCode))
        }
      #endif
      return NetworkConnectionState(type: type)
    }

    func update(to next: NetworkConnectionState, at time: Date) {
      let (previous, notified): (NetworkConnectionState?, [Observer]) = lock.withLock {
        let previous = state
        guard previous != next else { return (nil, []) }
        state = next
        return (previous, self.observers)
      }
      guard let previous else { return }
      notified.forEach { $0(previous, next, time) }
    }
  }

#endif
