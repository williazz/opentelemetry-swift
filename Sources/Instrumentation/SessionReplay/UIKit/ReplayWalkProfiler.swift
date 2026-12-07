/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import Foundation
  import OpenTelemetryApi
  import QuartzCore

  /// Diagnostic: with SESSION_REPLAY_PROFILE=on, times each subtree of a slow walk and emits the
  /// slowest as a session.replay.profile log record.
  @MainActor
  final class ReplayWalkProfiler {
    static let shared: ReplayWalkProfiler? = {
      let env = ProcessInfo.processInfo.environment["SESSION_REPLAY_PROFILE"] ?? UserDefaults.standard.string(forKey: "SESSION_REPLAY_PROFILE")
      return env == "nodes" ? ReplayWalkProfiler() : nil
    }()

    struct Entry { var name: String; var depth: Int; var ms: Double; var nodes: Int; var frame: CGRect }
    private var entries: [Entry] = []
    private var spans: [String: (ms: Double, count: Int)] = [:]
    private var windows: [(String, Double, Int)] = []
    private let logger = OpenTelemetry.instance.loggerProvider.loggerBuilder(instrumentationScopeName: "io.opentelemetry.sessionreplay.profile").build()

    func begin() { entries.removeAll(); spans.removeAll(); windows.removeAll() }
    func node(_ name: String, depth: Int, ms: Double, nodes: Int, frame: CGRect) {
      if ms >= 1.5 { entries.append(Entry(name: name, depth: depth, ms: ms, nodes: nodes, frame: frame)) }
    }
    func span(_ name: String, ms: Double) {
      var value = spans[name] ?? (0, 0)
      value.ms += ms
      value.count += 1
      spans[name] = value
    }
    func window(_ name: String, ms: Double, nodes: Int) { windows.append((name, ms, nodes)) }

    func end(totalMs: Double, nodes: Int, wireframes: Int) {
      guard totalMs >= 12 else { return }
      let top = entries.sorted { $0.ms > $1.ms }.prefix(40)
      var body: [String: Any] = ["ms": totalMs, "nodes": nodes, "wf": wireframes]
      body["windows"] = windows.map { ["name": $0.0, "ms": $0.1, "nodes": $0.2] }
      body["spans"] = spans.map { ["name": $0.key, "ms": $0.value.ms, "n": $0.value.count] }
      body["top"] = top.map { ["name": $0.name, "d": $0.depth, "ms": $0.ms, "nodes": $0.nodes,
                                "f": [Int($0.frame.minX), Int($0.frame.minY), Int($0.frame.width), Int($0.frame.height)]] }
      guard let data = try? JSONSerialization.data(withJSONObject: body), let text = String(data: data, encoding: .utf8) else { return }
      logger.logRecordBuilder().setEventName("session.replay.profile").setBody(.string(text)).emit()
    }
  }
#endif
