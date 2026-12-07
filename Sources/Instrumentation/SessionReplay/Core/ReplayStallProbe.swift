/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// Diagnostic: with SESSION_REPLAY_PROFILE=on, records scheduler events and main-queue and
/// capture-queue latency, and emits them as a session.replay.stall log record when a walk starts
/// more than 1.2 s after the previous one.
final class ReplayStallProbe: @unchecked Sendable {
  static let shared: ReplayStallProbe? = {
    let env = ProcessInfo.processInfo.environment["SESSION_REPLAY_PROFILE"] ?? UserDefaults.standard.string(forKey: "SESSION_REPLAY_PROFILE")
    return env == "on" || env == "nodes" ? ReplayStallProbe() : nil
  }()

  private let lock = NSLock()
  private var events: [[Any]] = []
  private var late: [[Any]] = []
  private var lastWalk: TimeInterval = 0
  private var walks = 0
  private var watching = false
  private var mainOut = false
  private var captureOut = false
  private let logger = OpenTelemetry.instance.loggerProvider.loggerBuilder(instrumentationScopeName: "io.opentelemetry.sessionreplay.stall").build()

  static func now() -> TimeInterval { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }

  /// CPU time of the calling thread, in seconds.
  static func threadCPU() -> TimeInterval {
    var spec = timespec()
    clock_gettime(CLOCK_THREAD_CPUTIME_ID, &spec)
    return Double(spec.tv_sec) + Double(spec.tv_nsec) / 1_000_000_000
  }

  func note(_ kind: String, _ a: Double = 0, _ b: Double = 0) {
    let t = Self.now()
    lock.withLock {
      guard events.count < 400 else { return }
      events.append([Int((t - lastWalk) * 1000), kind, (a * 10).rounded() / 10, (b * 10).rounded() / 10])
    }
  }

  func walkStarted() {
    let t = Self.now()
    let body: [String: Any]? = lock.withLock {
      defer { events.removeAll(); late.removeAll(); lastWalk = t; walks += 1 }
      guard lastWalk > 0, t - lastWalk > 1.2 else { return nil }
      return ["gap_ms": Int((t - lastWalk) * 1000), "walk": walks, "events": events, "late": late]
    }
    guard let body, let data = try? JSONSerialization.data(withJSONObject: body),
          let text = String(data: data, encoding: .utf8) else { return }
    logger.logRecordBuilder().setEventName("session.replay.stall").setBody(.string(text)).emit()
  }

  /// Emits a session.replay.slowwalk record with the walk's wall and thread CPU time and the
  /// main-queue lateness seen since the previous walk.
  func slowWalk(ms: Double, cpuMs: Double) {
    let body: [String: Any] = lock.withLock { ["ms": (ms * 10).rounded() / 10, "cpu_ms": (cpuMs * 10).rounded() / 10, "late": late] }
    guard let data = try? JSONSerialization.data(withJSONObject: body), let text = String(data: data, encoding: .utf8) else { return }
    logger.logRecordBuilder().setEventName("session.replay.slowwalk").setBody(.string(text)).emit()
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
            let ms = (Self.now() - sent) * 1000
            var mode = ""
            #if canImport(Darwin)
              mode = RunLoop.main.currentMode?.rawValue ?? "none"
            #endif
            lock.withLock { mainOut = false }
            if ms > 100 { record("main", ms, mode) }
          }
        }
        if lock.withLock({ defer { captureOut = true }; return !captureOut }) {
          captureQueue.async { [self] in
            let ms = (Self.now() - sent) * 1000
            lock.withLock { captureOut = false }
            if ms > 100 { record("capture", ms, "") }
          }
        }
      }
    }
    thread.qualityOfService = .userInitiated
    thread.start()
  }

  private func record(_ queue: String, _ ms: Double, _ mode: String) {
    let t = Self.now()
    lock.withLock {
      guard late.count < 200 else { return }
      late.append([Int((t - lastWalk) * 1000), queue, Int(ms), mode])
    }
  }
}
