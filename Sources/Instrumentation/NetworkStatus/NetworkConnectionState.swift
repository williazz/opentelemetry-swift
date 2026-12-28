/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// The device's network connection at one moment: its type and, on a cellular connection, its radio technology and
/// carrier.
public struct NetworkConnectionState: Equatable, Sendable {
  /// The `network.connection.type`: `wifi`, `cell`, `wired`, `unavailable` or `unknown`.
  public let type: String

  /// The `network.connection.subtype`, such as `lte` or `nr`, on a cellular connection whose radio technology is known.
  public let subtype: String?

  /// The `network.carrier.name`.
  public let carrierName: String?

  /// The `network.carrier.icc`.
  public let carrierIcc: String?

  /// The `network.carrier.mcc`.
  public let carrierMcc: String?

  /// The `network.carrier.mnc`.
  public let carrierMnc: String?

  init(type: String,
       subtype: String? = nil,
       carrierName: String? = nil,
       carrierIcc: String? = nil,
       carrierMcc: String? = nil,
       carrierMnc: String? = nil) {
    self.type = type
    self.subtype = subtype
    self.carrierName = carrierName
    self.carrierIcc = carrierIcc
    self.carrierMcc = carrierMcc
    self.carrierMnc = carrierMnc
  }

  /// The state as attributes, leaving out what is unknown.
  public var attributes: [String: AttributeValue] {
    var attributes: [String: AttributeValue] = [SemanticConventions.Network.connectionType.rawValue: .string(type)]
    let optional: [(SemanticConventions.Network, String?)] = [
      (.connectionSubtype, subtype),
      (.carrierName, carrierName),
      (.carrierIcc, carrierIcc),
      (.carrierMcc, carrierMcc),
      (.carrierMnc, carrierMnc)
    ]
    for (key, value) in optional {
      if let value {
        attributes[key.rawValue] = .string(value)
      }
    }
    return attributes
  }
}
