// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0
//
// The host's own NWPathMonitor, the truth for the `netflap` scenario: the simulator shares the
// host's network, so a path change the app should see is one this process sees. Prints one JSON
// line per path update with the wall clock in nanoseconds.

import Foundation
import Network

setvbuf(stdout, nil, _IOLBF, 0)
let monitor = NWPathMonitor()
monitor.pathUpdateHandler = { path in
  let wallNanoseconds = UInt64(Date().timeIntervalSince1970 * 1_000_000_000)
  let types: [(NWInterface.InterfaceType, String)] = [(.wifi, "wifi"), (.cellular, "cellular"), (.wiredEthernet, "wired"), (.other, "other")]
  let uses = types.filter { path.usesInterfaceType($0.0) }.map { "\"\($0.1)\"" }.joined(separator: ",")
  print("{\"t_ns\":\(wallNanoseconds),\"status\":\"\(path.status)\",\"uses\":[\(uses)]}")
}
monitor.start(queue: DispatchQueue(label: "pathwatch"))
dispatchMain()
