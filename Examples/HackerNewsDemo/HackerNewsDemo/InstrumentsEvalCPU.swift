/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Darwin
import Foundation

// Scenarios for the CPU, concurrency and energy instrumentations: `device.profile` and
// `device.runloop` (mainthread), `device.activity` (activity) and `device.thermal` (thermal).
// Each waits out the 60 s window those events report on, so one event covers the whole script.
// Keep the labels in sync with Examples/InstrumentsEval/score/cpu.py.
enum InstrumentsEvalCPU {
  /// Seconds from the script's start to its end: past the first 60 s window, which opens at
  /// install, a second or two before the script starts.
  static let windowWait: TimeInterval = 64

  // MARK: mainthread

  /// Main-thread work in three functions with known shares, 5 : 3 : 2, plus a blocked wait, in a
  /// seeded order; then run loop phases of known pass counts and lengths.
  static func runMainThread() {
    let start = Date()
    var generator = SeededGenerator(seed: InstrumentsEvalScenario.seed)
    var blocks: [(String, TimeInterval)] = []
    for _ in 0 ..< 6 {
      blocks += [("a", 0.25), ("b", 0.15), ("c", 0.10), ("wait", 0.10)]
    }
    for (function, seconds) in blocks.shuffled(using: &generator) {
      Thread.sleep(forTimeInterval: 0.15)
      InstrumentsEvalScenario.truth("kind=profile fn=\(function) ms=\(Int(seconds * 1000))") {
        DispatchQueue.main.sync {
          switch function {
          case "a": profileLeafA(seconds: seconds)
          case "b": profileLeafB(seconds: seconds)
          case "c": profileLeafC(seconds: seconds)
          default: profileWait(seconds: seconds)
          }
        }
      }
    }
    Thread.sleep(forTimeInterval: 1)
    // Run loop phases: (passes, busy ms, interval ms).
    for (passes, busyMs, intervalMs) in [(150, 4, 20), (60, 12, 50), (20, 40, 150), (4, 300, 800)] {
      InstrumentsEvalScenario.truth("kind=runloop passes=\(passes) busy_ms=\(busyMs) interval_ms=\(intervalMs)") {
        for _ in 0 ..< passes {
          DispatchQueue.main.async { InstrumentsEvalScenario.spin(seconds: Double(busyMs) / 1000) }
          Thread.sleep(forTimeInterval: Double(intervalMs) / 1000)
        }
      }
      Thread.sleep(forTimeInterval: 1)
    }
    waitOutWindow(since: start)
  }

  // Each leaf spins in its own loop with its own constant: leaves that only called `spin` were
  // merged and tail-called away in Release, so no stack showed them.
  @inline(never) static func profileLeafA(seconds: TimeInterval) {
    let end = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)
    var x: UInt64 = 1
    while DispatchTime.now().uptimeNanoseconds < end {
      x = x &* 6_364_136_223_846_793_005 &+ 1
    }
    InstrumentsEvalScenario.blackHole(x)
  }

  @inline(never) static func profileLeafB(seconds: TimeInterval) {
    let end = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)
    var x: UInt64 = 2
    while DispatchTime.now().uptimeNanoseconds < end {
      x = x &* 2_862_933_555_777_941_757 &+ 3
    }
    InstrumentsEvalScenario.blackHole(x)
  }

  @inline(never) static func profileLeafC(seconds: TimeInterval) {
    let end = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)
    var x: UInt64 = 3
    while DispatchTime.now().uptimeNanoseconds < end {
      x = x &* 3_202_034_522_624_059_733 &+ 5
    }
    InstrumentsEvalScenario.blackHole(x)
  }

  /// The main thread blocked on a semaphore no one signals in time.
  @inline(never) static func profileWait(seconds: TimeInterval) {
    let result = DispatchSemaphore(value: 0).wait(timeout: .now() + seconds)
    InstrumentsEvalScenario.blackHole(result == .success ? 42 : 7)
  }

  // MARK: activity

  /// Named threads with known CPU, threads making known numbers of system calls and page faults,
  /// and idle threads that raise the thread count, inside one `device.activity` window. Every
  /// thread lives until the window ends: the event lists the threads alive at its end. The work
  /// starts in the second window, `activitySecondWindowStart` after the process starts: the first
  /// starts during launch's burst of page faults, which Activity Monitor's one-second samples
  /// can't place, and without injected faults the second holds too few for a 5 % bound.
  static func runActivity() {
    if let processStart = processStartTime() {
      waitOutWindow(since: processStart, seconds: activitySecondWindowStart)
    }
    InstrumentsEvalScenario.mark("activity-start")
    let start = Date()
    let group = DispatchGroup()
    let release = DispatchSemaphore(value: 0)
    func thread(_ name: String, _ body: @escaping () -> Void) {
      group.enter()
      let thread = Thread {
        body()
        group.leave()
        _ = release.wait(timeout: .now() + windowWait)
      }
      thread.name = name
      thread.start()
    }
    InstrumentsEvalScenario.truth("kind=activity step=threads") {
      thread("eval.burn.3s") { InstrumentsEvalScenario.spin(seconds: 3) }
      thread("eval.burn.1500ms") { InstrumentsEvalScenario.spin(seconds: 1.5) }
      thread("eval.syscalls") {
        InstrumentsEvalScenario.truth("kind=activity step=syscalls n=\(syscallCount)") {
          for _ in 0 ..< syscallCount {
            _ = close(-1)
          }
        }
      }
      thread("eval.faults") {
        let pageSize = Int(vm_page_size)
        InstrumentsEvalScenario.truth("kind=activity step=faults n=\(faultMappings * faultMappingBytes / pageSize)") {
          for _ in 0 ..< faultMappings {
            guard let region = mmap(nil, faultMappingBytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
                  region != MAP_FAILED else { continue }
            for offset in stride(from: 0, to: faultMappingBytes, by: pageSize) {
              region.storeBytes(of: 1, toByteOffset: offset, as: UInt8.self)
            }
            munmap(region, faultMappingBytes)
          }
        }
      }
      group.wait()
    }
    let idle = DispatchSemaphore(value: 0)
    InstrumentsEvalScenario.truth("kind=activity step=idle-threads n=\(idleThreadCount)") {
      for index in 0 ..< idleThreadCount {
        let thread = Thread { _ = idle.wait(timeout: .now() + windowWait) }
        thread.name = "eval.idle.\(index)"
        thread.start()
      }
    }
    waitOutWindow(since: start)
    for _ in 0 ..< idleThreadCount {
      idle.signal()
    }
    for _ in 0 ..< 4 {
      release.signal()
    }
  }

  static let syscallCount = 50_000
  static let activitySecondWindowStart: TimeInterval = 63
  static let faultMappings = 5
  static let faultMappingBytes = 16 << 20
  static let idleThreadCount = 16

  // MARK: thermal

  /// Every core busy for four minutes, which takes an iPhone out of nominal thermal state in
  /// most rooms, then two minutes to cool. Device only.
  static func runThermal() {
    InstrumentsEvalScenario.truth("kind=thermal step=burn") {
      let group = DispatchGroup()
      for _ in 0 ..< ProcessInfo.processInfo.activeProcessorCount {
        group.enter()
        Thread.detachNewThread {
          InstrumentsEvalScenario.spin(seconds: 240)
          group.leave()
        }
      }
      group.wait()
    }
    InstrumentsEvalScenario.truth("kind=thermal step=cool") { Thread.sleep(forTimeInterval: 120) }
  }

  private static func waitOutWindow(since start: Date, seconds: TimeInterval = windowWait) {
    let remaining = seconds - Date().timeIntervalSince(start)
    if remaining > 0 {
      Thread.sleep(forTimeInterval: remaining)
    }
  }

  private static func processStartTime() -> Date? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return nil }
    let start = info.kp_proc.p_starttime
    return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1_000_000)
  }
}
