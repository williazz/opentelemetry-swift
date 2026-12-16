/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Darwin
import Foundation
import os

// Driven by Examples/InstrumentsIOEval/mac/run.sh. Launched with `-IOEVAL <scenario>`, the app plays one fixed script
// while xctrace records it. Each injected operation is bracketed by a `truth` signpost and `sync` events carry the
// wall clock, so the scorer can put span timestamps on the trace's time base. When the script ends the app writes
// Documents/run.json with its own cost and marks `done`.
enum Scenarios {
  static let log = OSLog(subsystem: "io.opentelemetry.io-eval", category: .pointsOfInterest)

  static func setting(_ key: String) -> String? {
    ProcessInfo.processInfo.environment[key] ?? UserDefaults.standard.string(forKey: key)
  }

  static func sync() {
    os_signpost(.event, log: log, name: "sync", "%{public}llu", UInt64(Date().timeIntervalSince1970 * 1e9))
  }

  static func mark(_ label: String) {
    os_signpost(.event, log: log, name: "mark", "%{public}@", label)
  }

  static func truth<T>(_ label: String, _ body: () throws -> T) rethrows -> T {
    let id = OSSignpostID(log: log)
    os_signpost(.begin, log: log, name: "truth", signpostID: id, "%{public}@", label)
    defer { os_signpost(.end, log: log, name: "truth", signpostID: id) }
    return try body()
  }

  static func run() {
    guard let scenario = setting("IOEVAL") else { return }
    let delay = setting("IOEVAL_DELAY").flatMap(TimeInterval.init) ?? 2
    DispatchQueue.global(qos: .userInitiated).async {
      Thread.sleep(forTimeInterval: delay)
      for _ in 0 ..< 3 {
        sync()
        Thread.sleep(forTimeInterval: 0.05)
      }
      mark("scenario=\(scenario) arm=\(Telemetry.arm) build=\(Telemetry.build)")
      let cost = Cost.start()
      switch scenario {
      case "coredata": CoreDataWork.run()
      case "net": NetWork.run()
      case "dyld", "launch": Thread.sleep(forTimeInterval: 3)
      case "tour": Tour.run(seconds: setting("IOEVAL_SECONDS").flatMap(TimeInterval.init) ?? 60)
      default: mark("unknown-scenario=\(scenario)")
      }
      Telemetry.flush()
      cost.write(scenario: scenario)
      sync()
      mark("done")
    }
  }
}

/// The app's own cost over the script: process CPU, main-thread CPU, footprint and the OTLP bytes its spans take.
struct Cost {
  let wallStart: Date
  let cpuStart: Double
  let mainStart: Double

  static func processCPU() -> Double {
    var time = timespec()
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &time)
    return Double(time.tv_sec) + Double(time.tv_nsec) / 1e9
  }

  nonisolated(unsafe) static var mainThread: thread_act_t = 0

  static func mainThreadCPU() -> Double {
    var info = thread_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        thread_info(mainThread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return 0 }
    return Double(info.user_time.seconds + info.system_time.seconds)
      + Double(info.user_time.microseconds + info.system_time.microseconds) / 1e6
  }

  static func footprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
  }

  static func start() -> Cost {
    DispatchQueue.main.sync { mainThread = mach_thread_self() }
    return Cost(wallStart: Date(), cpuStart: processCPU(), mainStart: mainThreadCPU())
  }

  func write(scenario: String) {
    let wall = Date().timeIntervalSince(wallStart)
    let object: [String: Any] = [
      "scenario": scenario, "arm": Telemetry.arm, "build": Telemetry.build,
      "wall_s": wall,
      "cpu_s": Cost.processCPU() - cpuStart,
      "main_cpu_s": Cost.mainThreadCPU() - mainStart,
      "footprint_bytes": Cost.footprint(),
      "otlp_bytes": Telemetry.exporter?.otlpBytes ?? 0,
      "spans": Telemetry.exporter?.spanCount ?? 0,
    ]
    if let data = try? JSONSerialization.data(withJSONObject: object) {
      try? data.write(to: Telemetry.documents.appendingPathComponent("run.json"))
    }
  }
}
