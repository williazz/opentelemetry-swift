/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

final class PlainDelegate: NSObject, URLSessionDataDelegate {}

/// Requests to public HTTPS hosts over three kinds of session, each host twice so the second reuses the first's
/// connection, each request in a `truth` signpost. The sessions stay open to the end, so every connection outlives
/// the Network Connections instrument's once-a-second sample.
enum NetWork {
  static let hosts = [
    "https://www.apple.com/robots.txt", "https://example.com/", "https://www.google.com/robots.txt",
    "https://httpbin.org/bytes/2048", "https://www.wikipedia.org/", "https://github.com/robots.txt",
  ]

  static func configuration() -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    return configuration
  }

  static func get(_ session: URLSession, _ url: String) {
    let done = DispatchSemaphore(value: 0)
    session.dataTask(with: URL(string: url)!) { _, _, _ in done.signal() }.resume()
    _ = done.wait(timeout: .now() + 15)
  }

  static func run() {
    let plain = URLSession(configuration: configuration())
    let delegated = URLSession(configuration: configuration(), delegate: PlainDelegate(), delegateQueue: nil)
    let async = URLSession(configuration: configuration())
    for host in hosts {
      for k in 0 ..< 2 {
        Scenarios.truth("kind=get session=handler k=\(k) url=\(host)") { get(plain, host) }
        Thread.sleep(forTimeInterval: 1.2)
      }
    }
    for host in hosts.prefix(3) {
      for k in 0 ..< 2 {
        Scenarios.truth("kind=get session=delegate k=\(k) url=\(host)") { get(delegated, host) }
        Thread.sleep(forTimeInterval: 1.2)
      }
    }
    for host in hosts.prefix(3) {
      for k in 0 ..< 2 {
        Scenarios.truth("kind=get session=async k=\(k) url=\(host)") {
          let done = DispatchSemaphore(value: 0)
          Task {
            _ = try? await async.data(from: URL(string: host)!)
            done.signal()
          }
          _ = done.wait(timeout: .now() + 15)
        }
        Thread.sleep(forTimeInterval: 1.2)
      }
    }
    Thread.sleep(forTimeInterval: 3)
    withExtendedLifetime([plain, delegated, async]) {}
  }
}
