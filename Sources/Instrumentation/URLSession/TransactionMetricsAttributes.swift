/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
#if canImport(Security)
  import Security
#endif

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// Describes the connection that carried a request, from the `URLSessionTaskMetrics` Foundation collects for it: the
/// same connections Instruments lists in its Network Connections instrument.
enum TransactionMetricsAttributes {
  // Defined in Sources/Instrumentation/SemanticConventions/model/swift/network.yaml, not upstream.
  static let connectionReused = "ios.network.connection.reused"
  static let dnsDuration = "ios.network.dns.duration"
  static let connectDuration = "ios.network.connect.duration"
  static let tlsDuration = "ios.network.tls.duration"

  /// The attributes of the last transaction that went to the network, or none when every transaction was served
  /// locally, from the cache or a push.
  @available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
  static func attributes(of metrics: URLSessionTaskMetrics) -> [String: AttributeValue] {
    guard let transaction = metrics.transactionMetrics.last(where: { $0.resourceFetchType == .networkLoad }) else {
      return [:]
    }
    var attributes = [String: AttributeValue]()

    if let name = transaction.networkProtocolName, let (version, transport) = protocolVersion(name) {
      attributes[SemanticConventions.Network.protocolName.rawValue] = .string("http")
      attributes[SemanticConventions.Network.protocolVersion.rawValue] = .string(version)
      attributes[SemanticConventions.Network.transport.rawValue] = .string(transport)
    }
    if let address = transaction.remoteAddress {
      attributes[SemanticConventions.Network.peerAddress.rawValue] = .string(address)
    }
    if let port = transaction.remotePort?.intValue {
      attributes[SemanticConventions.Network.peerPort.rawValue] = .int(port)
    }
    if let port = transaction.localPort?.intValue {
      attributes[SemanticConventions.Network.localPort.rawValue] = .int(port)
    }
    if let version = transaction.negotiatedTLSProtocolVersion, let name = tlsVersion(version) {
      attributes[SemanticConventions.Tls.protocolName.rawValue] = .string("tls")
      attributes[SemanticConventions.Tls.protocolVersion.rawValue] = .string(name)
    }

    attributes[connectionReused] = .bool(transaction.isReusedConnection)
    if let duration = seconds(transaction.domainLookupStartDate, transaction.domainLookupEndDate) {
      attributes[dnsDuration] = .double(duration)
    }
    if let duration = seconds(transaction.connectStartDate, transaction.connectEndDate) {
      attributes[connectDuration] = .double(duration)
    }
    if let duration = seconds(transaction.secureConnectionStartDate, transaction.secureConnectionEndDate) {
      attributes[tlsDuration] = .double(duration)
    }

    let sent = transaction.countOfRequestHeaderBytesSent + transaction.countOfRequestBodyBytesSent
    let received = transaction.countOfResponseHeaderBytesReceived + transaction.countOfResponseBodyBytesReceived
    if sent > 0 {
      attributes[SemanticConventions.Http.requestSize.rawValue] = .int(Int(sent))
    }
    if received > 0 {
      attributes[SemanticConventions.Http.responseSize.rawValue] = .int(Int(received))
    }
    return attributes
  }

  /// `network.protocol.version` and `network.transport` for an ALPN protocol ID.
  static func protocolVersion(_ alpn: String) -> (String, String)? {
    switch alpn.lowercased() {
    case "http/1.0": ("1.0", "tcp")
    case "http/1.1": ("1.1", "tcp")
    case "h2", "h2c": ("2", "tcp")
    case "h3": ("3", "quic")
    default: nil
    }
  }

  @available(macOS 10.15, iOS 13.0, tvOS 13.0, watchOS 6.0, *)
  static func tlsVersion(_ version: tls_protocol_version_t) -> String? {
    switch version {
    case .TLSv10: "1.0"
    case .TLSv11: "1.1"
    case .TLSv12: "1.2"
    case .TLSv13: "1.3"
    default: nil
    }
  }

  private static func seconds(_ start: Date?, _ end: Date?) -> Double? {
    guard let start, let end, end >= start else { return nil }
    return end.timeIntervalSince(start)
  }
}
