// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0
//
// Takes the primary IPv4 service's state out of configd and puts it back, which is how macOS
// reports a lost and a regained network to every process, simulators included. Removing only the
// default route reaches the host's NWPathMonitor but not a simulator's. Run as root:
//
//   netstate down    saves the state to /var/tmp/netstate-ipv4.plist and removes it
//   netstate up      restores the saved state, if any

import Foundation
import SystemConfiguration

let saved = "/var/tmp/netstate-ipv4.plist"
let store = SCDynamicStoreCreate(nil, "netstate" as CFString, nil, nil)!
switch CommandLine.arguments.dropFirst().first {
case "down":
  let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
  guard let service = global?["PrimaryService"] as? String else { exit(0) }
  let key = "State:/Network/Service/\(service)/IPv4"
  guard let value = SCDynamicStoreCopyValue(store, key as CFString) else { exit(0) }
  let data = try PropertyListSerialization.data(fromPropertyList: ["key": key, "value": value], format: .binary, options: 0)
  try data.write(to: URL(fileURLWithPath: saved))
  exit(SCDynamicStoreRemoveValue(store, key as CFString) ? 0 : 1)
case "up":
  guard let data = FileManager.default.contents(atPath: saved),
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
        let key = plist["key"] as? String, let value = plist["value"] else { exit(0) }
  exit(SCDynamicStoreSetValue(store, key as CFString, value as CFPropertyList) ? 0 : 1)
default:
  print("usage: netstate down|up")
  exit(2)
}
