/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// Diagnostic: with SESSION_REPLAY_TRACE=on, records every scheduler event, the main and capture
/// queues' lateness, layer changes and app state, and emits them with each walk as a
/// session.replay.trace log record.
final class ReplayTrace: @unchecked Sendable {
  static let shared: ReplayTrace? = {
    let env = ProcessInfo.processInfo.environment["SESSION_REPLAY_TRACE"] ?? UserDefaults.standard.string(forKey: "SESSION_REPLAY_TRACE")
    return env == "on" ? ReplayTrace() : nil
  }()

  /// The app's state, set by the UIKit layer: "active", "inactive" or "background".
  nonisolated(unsafe) static var appState: @Sendable () -> String = { "" }

  /// Eval probe: SESSION_REPLAY_SWIFTUI_BUDGET_MS overrides the per-walk SwiftUI read budget.
  /// Seconds between the frames an animating image view sends, from `SESSION_REPLAY_GIF_INTERVAL_MS`; unset sends none.
  static let gifFrameInterval: TimeInterval? = {
    let env = ProcessInfo.processInfo.environment["SESSION_REPLAY_GIF_INTERVAL_MS"] ?? UserDefaults.standard.string(forKey: "SESSION_REPLAY_GIF_INTERVAL_MS")
    return env.flatMap { Double($0) }.map { $0 / 1000 }
  }()

  static let swiftUIBudget: TimeInterval? = {
    let env = ProcessInfo.processInfo.environment["SESSION_REPLAY_SWIFTUI_BUDGET_MS"] ?? UserDefaults.standard.string(forKey: "SESSION_REPLAY_SWIFTUI_BUDGET_MS")
    return env.flatMap { Double($0) }.map { $0 / 1000 }
  }()

  private let lock = NSLock()
  private var frames = 0
  private var dropped = 0
  private var events: [[Any]] = []
  private var walks = 0
  private var layerChanges = 0
  private var watching = false
  private var mainOut = false
  private var captureOut = false
  private let logger = OpenTelemetry.instance.loggerProvider.loggerBuilder(instrumentationScopeName: "io.opentelemetry.sessionreplay.trace").build()

  static func now() -> TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

  private static func ms(_ value: Double) -> Double { (value * 10).rounded() / 10 }

  /// Records one event at uptime `at` with up to three numbers.
  func note(_ kind: String, _ a: Double = 0, _ b: Double = 0, _ c: String = "") {
    let t = Self.now()
    lock.withLock {
      guard events.count < 300 else { return }
      events.append([Int(t * 1000), kind, Self.ms(a), Self.ms(b), c])
    }
  }

  /// Counts one display-link frame and the frames missed before it.
  func frame(missed: Int) {
    lock.withLock { frames += 1; dropped += missed }
  }

  func layerChanged() {
    lock.withLock { layerChanges += 1 }
  }

  /// Emits the events since the previous walk, with this walk's main-thread milliseconds, the
  /// run-loop mode it ran in, the app state and the layer changes counted since the last walk.
  func walked(startedAt start: TimeInterval, ms: Double, mode: String) {
    let state = Self.appState()
    let body: [String: Any] = lock.withLock {
      defer { events.removeAll(); layerChanges = 0; walks += 1 }
      return ["w": walks, "t": Int(start * 1000), "ms": Self.ms(ms), "mode": mode, "app": state,
              "layers": layerChanges, "ev": events, "fr": frames, "dr": dropped, "wall": Int(Date().timeIntervalSince1970 * 1000)]
    }
    guard let data = try? JSONSerialization.data(withJSONObject: body), let text = String(data: data, encoding: .utf8) else { return }
    logger.logRecordBuilder().setEventName("session.replay.trace").setBody(.string(text)).emit()
  }

  /// Pings the main queue and the capture queue every 50 ms from a background thread, one ping
  /// outstanding per queue, and records each ping answered more than 100 ms late.
  func watch(captureQueue: DispatchQueue) {
    let start: Bool = lock.withLock { defer { watching = true }; return !watching }
    guard start else { return }
    let thread = Thread { [self] in
      while true {
        Thread.sleep(forTimeInterval: 0.05)
        let sent = Self.now()
        if lock.withLock({ defer { mainOut = true }; return !mainOut }) {
          DispatchQueue.main.async { [self] in
            let late = Self.now() - sent
            let mode = RunLoop.main.currentMode?.rawValue ?? "none"
            lock.withLock { mainOut = false }
            if late > 0.1 { note("mainLate", late * 1000, 0, mode) }
          }
        }
        if lock.withLock({ defer { captureOut = true }; return !captureOut }) {
          captureQueue.async { [self] in
            let late = Self.now() - sent
            lock.withLock { captureOut = false }
            if late > 0.1 { note("cqLate", late * 1000) }
          }
        }
      }
    }
    thread.qualityOfService = .userInitiated
    thread.start()
  }
}
