/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if !os(watchOS)

  import Foundation

  import Network
  import OpenTelemetryApi

  public final class NetworkMonitor: NetworkMonitorProtocol, @unchecked Sendable {
    let monitor = NWPathMonitor()
    var connection: Connection = .unavailable
    var connectionType: String?
    private var pathObservers: [@Sendable () -> Void] = []
    let monitorQueue = DispatchQueue(label: "OTel-Network-Monitor")
    let lock = NSLock()

    deinit {
      monitor.cancel()
    }

    public init() throws {
      let pathHandler: @Sendable (NWPath) -> Void = { (path: NWPath) in
        let availableInterfaces = path.availableInterfaces
        let wifiInterface = self.getWifiInterface(interfaces: availableInterfaces)
        let cellInterface = self.getCellInterface(interfaces: availableInterfaces)
        var availableInterface: Connection = .unavailable
        if cellInterface != nil {
          availableInterface = .cellular
        }
        if wifiInterface != nil {
          availableInterface = .wifi
        }
        self.lock.lock()
        switch path.status {
        case .requiresConnection, .satisfied:
          self.connection = availableInterface
        case .unsatisfied:
          self.connection = .unavailable
        @unknown default:
          self.connection = .unavailable
        }
        self.connectionType = Self.connectionType(of: path)
        let observers = self.pathObservers
        self.lock.unlock()
        observers.forEach { $0() }
      }
      monitor.pathUpdateHandler = pathHandler
      monitor.start(queue: monitorQueue)
    }

    public func getConnection() -> Connection {
      lock.lock()
      defer {
        lock.unlock()
      }
      return connection
    }

    /// The `network.connection.type` of the last path, or nil before the first one arrives.
    func getConnectionType() -> String? {
      lock.withLock { connectionType }
    }

    /// Calls `observer` on the monitor's queue after every path update.
    func addPathObserver(_ observer: @escaping @Sendable () -> Void) {
      lock.withLock { pathObservers.append(observer) }
    }

    static func connectionType(of path: NWPath) -> String {
      connectionType(status: path.status, usesInterfaceType: path.usesInterfaceType)
    }

    static func connectionType(status: NWPath.Status, usesInterfaceType: (NWInterface.InterfaceType) -> Bool) -> String {
      typealias ConnectionType = SemanticConventions.Network.ConnectionTypeValues
      switch status {
      case .satisfied, .requiresConnection:
        if usesInterfaceType(.wifi) {
          return ConnectionType.wifi.description
        }
        if usesInterfaceType(.cellular) {
          return ConnectionType.cell.description
        }
        if usesInterfaceType(.wiredEthernet) {
          return ConnectionType.wired.description
        }
        return ConnectionType.unknown.description
      case .unsatisfied:
        return ConnectionType.unavailable.description
      @unknown default:
        return ConnectionType.unknown.description
      }
    }

    func getCellInterface(interfaces: [NWInterface]) -> NWInterface? {
      var foundInterface: NWInterface?
      interfaces.forEach { interface in
        if interface.type == .cellular {
          foundInterface = interface
        }
      }
      return foundInterface
    }

    func getWifiInterface(interfaces: [NWInterface]) -> NWInterface? {
      var foundInterface: NWInterface?
      interfaces.forEach { interface in
        if interface.type == .wifi {
          foundInterface = interface
        }
      }
      return foundInterface
    }
  }

#endif
