/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
import OpenTelemetrySdk
import os
import SignPostIntegration
import UIKit

// Driven by Examples/InstrumentsEval. When the app is launched with `INSTRUMENTS_EVAL=<scenario>`
// (environment or `-INSTRUMENTS_EVAL <scenario>` launch argument) it plays one fixed script of
// known events while xctrace records it, so the eval can score the telemetry against what
// Instruments saw. Every injected event is bracketed by a `truth` signpost, and `sync` events carry
// the wall clock so the scorer can put OTel timestamps on the trace's time base. Keep the scenario
// names and the signpost formats in sync with Examples/InstrumentsEval/scenarios.json and
// Examples/InstrumentsEval/score/xctrace_tables.py.
enum InstrumentsEvalScenario {
  static let scenarioSetting = "INSTRUMENTS_EVAL"
  /// `on` (every instrumentation), `off` (no OpenTelemetry at all) or `noreplay` (all but replay).
  static let armSetting = "INSTRUMENTS_EVAL_ARM"
  static let seedSetting = "INSTRUMENTS_EVAL_SEED"
  /// Base URL of the harness's fault server, which serves `/eval/bytes` and proxies OTLP.
  static let serverSetting = "INSTRUMENTS_EVAL_SERVER"
  static let crashTypeSetting = "INSTRUMENTS_EVAL_CRASH"
  /// Seconds to wait after the first activation before the script starts, for a recording that
  /// attaches to the running app instead of launching it.
  static let delaySetting = "INSTRUMENTS_EVAL_DELAY"
  static let scope = "HackerNewsDemo.InstrumentsEval"
  /// `legacy` (SignPostIntegration, the default) or `modern` (OSSignposterIntegration).
  static let signpostSetting = "INSTRUMENTS_EVAL_SIGNPOST"

  /// Seconds between metric exports: 1 by default, so readings can be paired with the trace, or the SDK's default
  /// of 60 for overhead and payload runs.
  static let metricIntervalSetting = "INSTRUMENTS_EVAL_METRIC_INTERVAL"
  static var metricInterval: TimeInterval {
    TelemetryConfig.setting(metricIntervalSetting).flatMap(TimeInterval.init) ?? 1
  }

  /// `all` (the default) registers a View selecting every instrument; `none` registers no View, so only the SDK's
  /// default aggregation can export an instrument.
  static let metricViewSetting = "INSTRUMENTS_EVAL_METRIC_VIEW"
  static var registersMetricView: Bool { TelemetryConfig.setting(metricViewSetting) != "none" }

  static func signpostProcessor() -> SpanProcessor {
    TelemetryConfig.setting(signpostSetting) == "modern" ? OSSignposterIntegration() : SignPostIntegration()
  }

  static var scenario: String? { TelemetryConfig.setting(scenarioSetting) }
  static var isEnabled: Bool { scenario != nil }
  static var arm: String { TelemetryConfig.setting(armSetting) ?? "on" }
  static var startsTelemetry: Bool { arm != "off" }
  static var replayEnabled: Bool { arm == "on" }
  static var seed: UInt64 { TelemetryConfig.setting(seedSetting).flatMap(UInt64.init) ?? 1 }
  static var serverURL: URL {
    TelemetryConfig.setting(serverSetting).flatMap(URL.init(string:)) ?? URL(string: "http://localhost:4400")!
  }

  static let signpostLog = OSLog(subsystem: "io.opentelemetry.instruments-eval", category: .pointsOfInterest)

  /// A point the scorer reads the wall clock from: the message is `Date()` in nanoseconds since 1970.
  static func sync() {
    let wallNanoseconds = UInt64(Date().timeIntervalSince1970 * 1_000_000_000)
    os_signpost(.event, log: signpostLog, name: "sync", "%{public}llu", wallNanoseconds)
  }

  /// Brackets one injected event. The label is `kind=<kind> key=value ...`.
  static func truth<T>(_ label: String, _ body: () -> T) -> T {
    let id = OSSignpostID(log: signpostLog)
    os_signpost(.begin, log: signpostLog, name: "truth", signpostID: id, "%{public}@", label)
    defer { os_signpost(.end, log: signpostLog, name: "truth", signpostID: id) }
    return body()
  }

  static func mark(_ label: String) {
    os_signpost(.event, log: signpostLog, name: "mark", "%{public}@", label)
  }

  private static var tracer: Tracer {
    OpenTelemetry.instance.tracerProvider.get(instrumentationName: scope)
  }

  static func run() {
    guard let scenario else { return }
    DispatchQueue.global(qos: .userInitiated).async {
      waitUntilActive()
      Thread.sleep(forTimeInterval: TelemetryConfig.setting(delaySetting).flatMap(TimeInterval.init) ?? 0)
      for _ in 0 ..< 3 {
        sync()
        Thread.sleep(forTimeInterval: 0.05)
      }
      mark("scenario=\(scenario) arm=\(arm) seed=\(seed)")
      switch scenario {
      case "launch", "idle": idle(seconds: 5)
      case "hang": runHangs()
      case "anr": runANR()
      case "jitter": runJitter()
      case "nav": runNavigation()
      case "network": runNetwork()
      case "retry": runRetry()
      case "cpu": runCPU()
      case "memory": runMemory()
      case "mem-warning": runMemoryWarnings()
      case "mem-pressure": runMemoryPressure()
      case "mem-vm": runVirtualMemory()
      case "signpost": runSignposts()
      case "crash": runCrash()
      case "crash-report": idle(seconds: 5)
      case "bgfg": idle(seconds: 18)
      case "tour": runTour()
      case "netflap": runNetworkFlap()
      case "netcost": runNetworkCost()
      default: mark("unknown-scenario=\(scenario)")
      }
      finish()
    }
  }

  private static func finish() {
    sync()
    Telemetry.forceFlush()
    sync()
    mark("done")
  }

  private static func waitUntilActive(timeout: TimeInterval = 60) {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      let isActive = DispatchQueue.main.sync {
        MainActor.assumeIsolated { UIApplication.shared.applicationState == .active }
      }
      if isActive {
        Thread.sleep(forTimeInterval: 1)
        return
      }
      Thread.sleep(forTimeInterval: 0.05)
    }
  }

  private static func idle(seconds: TimeInterval) {
    tick(for: seconds, every: 0.5, phase: "idle")
  }

  /// Starts and ends a short span every `interval`, so Vitals reads CPU and memory on a schedule
  /// the scorer knows.
  private static func tick(for seconds: TimeInterval, every interval: TimeInterval, phase: String) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
      let span = tracer.spanBuilder(spanName: "eval.tick").startSpan()
      span.setAttribute(key: "eval.phase", value: phase)
      span.end()
      Thread.sleep(forTimeInterval: interval)
    }
  }

  // MARK: Hangs

  /// Main-thread blocks around the 250 ms hang threshold, in a seeded order.
  static let hangDurationsMs = [100, 200, 240, 260, 300, 500, 1000, 2000]

  private static func runHangs() {
    var generator = SeededGenerator(seed: seed)
    for ms in hangDurationsMs.shuffled(using: &generator) {
      Thread.sleep(forTimeInterval: 1.5)
      DispatchQueue.main.sync { blockMainThread(milliseconds: ms, kind: "hang") }
    }
    Thread.sleep(forTimeInterval: 2)
  }

  private static func runANR() {
    Thread.sleep(forTimeInterval: 1)
    DispatchQueue.main.sync { blockMainThread(milliseconds: 6500, kind: "anr") }
    Thread.sleep(forTimeInterval: 3)
  }

  @inline(never)
  static func blockMainThread(milliseconds: Int, kind: String) {
    truth("kind=\(kind) ms=\(milliseconds)") {
      spin(seconds: Double(milliseconds) / 1000)
    }
  }

  @inline(never)
  static func spin(seconds: TimeInterval) {
    let end = DispatchTime.now().uptimeNanoseconds + UInt64(seconds * 1_000_000_000)
    var x: UInt64 = 0
    while DispatchTime.now().uptimeNanoseconds < end {
      x = x &* 6_364_136_223_846_793_005 &+ 1
    }
    blackHole(x)
  }

  @inline(never)
  static func blackHole(_ value: UInt64) {
    if value == 42 { print("") }
  }

  // MARK: Jitter

  /// Phases of short main-thread passes while a display-link animation commits every frame.
  /// (busy ms, interval ms): 60/100 and 12/20 are 60 % busy, over the demo's 0.5 busy rate;
  /// 30/100 is 30 %, under it.
  static let jitterPhases: [(busyMs: Int, intervalMs: Int)] = [(60, 100), (30, 100), (12, 20)]

  private static func runJitter() {
    let animator = DispatchQueue.main.sync { MainActor.assumeIsolated { FrameAnimator() } }
    Thread.sleep(forTimeInterval: 2)
    var generator = SeededGenerator(seed: seed)
    for phase in jitterPhases.shuffled(using: &generator) {
      truth("kind=jitter busy_ms=\(phase.busyMs) interval_ms=\(phase.intervalMs)") {
        let end = Date().addingTimeInterval(3)
        while Date() < end {
          DispatchQueue.main.async { spin(seconds: Double(phase.busyMs) / 1000) }
          Thread.sleep(forTimeInterval: Double(phase.intervalMs) / 1000)
        }
      }
      Thread.sleep(forTimeInterval: 2.5)
    }
    DispatchQueue.main.sync { MainActor.assumeIsolated { animator.stop() } }
  }

  // MARK: Navigation

  private static func runNavigation() {
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.main.async {
      ScreenNavigationScenario.run(onStep: { index in mark("nav step=\(index)") }) { done.signal() }
    }
    done.wait()
    Thread.sleep(forTimeInterval: 1.5)
  }

  // MARK: Network

  struct Request {
    let bytes: Int
    let delayMs: Int
    let status: Int
  }

  /// Each request once, in a seeded order, four at a time.
  static let networkRequests: [Request] = {
    var requests: [Request] = []
    for bytes in [1_000, 100_000, 1_000_000] {
      for status in [200, 404, 500] {
        for delayMs in [0, 300] {
          requests.append(Request(bytes: bytes, delayMs: delayMs, status: status))
        }
      }
    }
    return requests
  }()

  private static func runNetwork() {
    var generator = SeededGenerator(seed: seed)
    let requests = networkRequests.shuffled(using: &generator)
    let session = URLSession.shared
    let gate = DispatchSemaphore(value: 4)
    let group = DispatchGroup()
    for (index, request) in requests.enumerated() {
      gate.wait()
      group.enter()
      var components = URLComponents(url: serverURL.appendingPathComponent("eval/bytes"), resolvingAgainstBaseURL: false)!
      components.queryItems = [
        URLQueryItem(name: "n", value: String(request.bytes)),
        URLQueryItem(name: "delay_ms", value: String(request.delayMs)),
        URLQueryItem(name: "status", value: String(request.status)),
        URLQueryItem(name: "i", value: String(index)),
      ]
      session.dataTask(with: components.url!) { _, _, _ in
        gate.signal()
        group.leave()
      }.resume()
    }
    // A refused connection and a client timeout.
    group.enter()
    session.dataTask(with: URL(string: "http://localhost:4499/eval/refused")!) { _, _, _ in group.leave() }.resume()
    group.enter()
    var timeout = URLRequest(url: serverURL.appendingPathComponent("eval/bytes").appending(queryItems: [
      URLQueryItem(name: "n", value: "1000"), URLQueryItem(name: "delay_ms", value: "4000"),
      URLQueryItem(name: "status", value: "200"), URLQueryItem(name: "i", value: "timeout"),
    ]))
    timeout.timeoutInterval = 1.5
    session.dataTask(with: timeout) { _, _, _ in group.leave() }.resume()
    group.wait()
    Thread.sleep(forTimeInterval: 2)
  }

  // MARK: OTLP retries

  /// One span every half second for 15 s; the fault server fails the exports on its own schedule.
  private static func runRetry() {
    for index in 0 ..< 30 {
      let span = tracer.spanBuilder(spanName: "eval.retry").startSpan()
      span.setAttribute(key: "eval.index", value: index)
      span.end()
      if index % 6 == 5 {
        Telemetry.forceFlush()
      }
      Thread.sleep(forTimeInterval: 0.5)
    }
    Thread.sleep(forTimeInterval: 8)
  }

  // MARK: CPU

  /// Threads spinning for 4 s each, with idle gaps between them.
  static let cpuPhases = [0, 1, 0, 2, 0, 4, 0]

  private static func runCPU() {
    for threads in cpuPhases {
      truth("kind=cpu threads=\(threads)") {
        let seconds: TimeInterval = threads == 0 ? 2.5 : 4
        let group = DispatchGroup()
        for _ in 0 ..< threads {
          group.enter()
          Thread.detachNewThread {
            spin(seconds: seconds)
            group.leave()
          }
        }
        tick(for: seconds, every: 0.25, phase: "cpu-\(threads)")
        group.wait()
      }
    }
  }

  // MARK: Memory

  nonisolated(unsafe) private static var retained: [UnsafeMutableRawPointer] = []

  private static func runMemory() {
    truth("kind=memory step=baseline") { tick(for: 3, every: 0.25, phase: "mem-baseline") }
    for megabytes in [100, 200] {
      truth("kind=memory step=alloc mb=\(megabytes)") {
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: megabytes << 20, alignment: 16384)
        memset(pointer, 1, megabytes << 20)
        retained.append(pointer)
        tick(for: 3, every: 0.25, phase: "mem-\(megabytes)")
      }
    }
    truth("kind=memory step=free") {
      retained.forEach { $0.deallocate() }
      retained.removeAll()
      tick(for: 3, every: 0.25, phase: "mem-free")
    }
    truth("kind=memory step=warning") {
      DispatchQueue.main.sync {
        MainActor.assumeIsolated {
          _ = UIApplication.shared.perform(NSSelectorFromString("_performMemoryWarning"))
        }
      }
      tick(for: 2, every: 0.25, phase: "mem-warning")
    }
  }

  /// UIKit memory warnings, simulated the way Xcode's Debug menu does, 2 s apart.
  private static func runMemoryWarnings() {
    tick(for: 2, every: 0.5, phase: "warn-baseline")
    for index in 1 ... 3 {
      truth("kind=mem-warning n=\(index)") {
        DispatchQueue.main.sync {
          MainActor.assumeIsolated {
            _ = UIApplication.shared.perform(NSSelectorFromString("_performMemoryWarning"))
          }
        }
      }
      tick(for: 2, every: 0.5, phase: "warn-\(index)")
    }
  }

  /// Real pressure: dirties memory in 32 MB steps until the system sends a memory warning or what is left of the
  /// limit falls under 200 MB, holds it for 2 s, then frees it all. Only meaningful on a device, where the app has a
  /// memory limit.
  private static func runMemoryPressure() {
    guard os_proc_available_memory() > 0 else {
      mark("no-memory-limit")
      return
    }
    tick(for: 2, every: 0.5, phase: "pressure-baseline")
    let warned = MemoryWarningLatch()
    var chunks: [UnsafeMutableRawPointer] = []
    let chunk = 32 << 20
    truth("kind=mem-ramp") {
      while !warned.isSet, chunks.count < 256 {
        let available = os_proc_available_memory()
        if available > 0, available < 200 << 20 { break }
        let pointer = UnsafeMutableRawPointer.allocate(byteCount: chunk, alignment: 16384)
        memset(pointer, 0xA5, chunk)
        chunks.append(pointer)
        Thread.sleep(forTimeInterval: 0.2)
      }
    }
    mark("ramp-end chunks=\(chunks.count) warned=\(warned.isSet)")
    tick(for: 2, every: 0.5, phase: "pressure-hold")
    truth("kind=mem-release") {
      chunks.forEach { $0.deallocate() }
      chunks.removeAll()
    }
    tick(for: 4, every: 0.5, phase: "pressure-after")
  }

  /// Known heap and virtual memory work, each step 3 s apart so 1 s metric exports bracket it.
  private static func runVirtualMemory() {
    tick(for: 3, every: 0.5, phase: "vm-baseline")
    let blockCount = 50_000
    var blocks: [UnsafeMutableRawPointer] = []
    blocks.reserveCapacity(blockCount)
    var heapBytes = 0
    truth("kind=mem-heap step=alloc") {
      for _ in 0 ..< blockCount {
        let block = malloc(1_000)!
        memset(block, 1, 1_000)
        heapBytes += malloc_size(block)
        blocks.append(block)
      }
    }
    mark("heap blocks=\(blockCount) bytes=\(heapBytes)")
    tick(for: 3, every: 0.5, phase: "vm-heap")
    let pageSize = Int(vm_page_size)
    let mappedBytes = 64 << 20
    let mapped = mmap(nil, mappedBytes, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)!
    truth("kind=mem-zerofill pages=\(mappedBytes / pageSize) page_size=\(pageSize)") {
      var offset = 0
      while offset < mappedBytes {
        mapped.storeBytes(of: UInt8(1), toByteOffset: offset, as: UInt8.self)
        offset += pageSize
      }
    }
    tick(for: 3, every: 0.5, phase: "vm-zerofill")
    truth("kind=mem-free") {
      munmap(mapped, mappedBytes)
      blocks.forEach { free($0) }
      blocks.removeAll()
    }
    tick(for: 4, every: 0.5, phase: "vm-after")
  }

  // MARK: Signposts

  private static func runSignposts() {
    for ms in [50, 200, 500] {
      truth("kind=span shape=sequential ms=\(ms)") {
        let span = tracer.spanBuilder(spanName: "eval.span.\(ms)ms").startSpan()
        Thread.sleep(forTimeInterval: Double(ms) / 1000)
        span.end()
      }
      Thread.sleep(forTimeInterval: 0.3)
    }
    truth("kind=span shape=nested") {
      let parent = tracer.spanBuilder(spanName: "eval.span.parent").startSpan()
      Thread.sleep(forTimeInterval: 0.2)
      let child = tracer.spanBuilder(spanName: "eval.span.child").setParent(parent).startSpan()
      Thread.sleep(forTimeInterval: 0.3)
      child.end()
      Thread.sleep(forTimeInterval: 0.2)
      parent.end()
    }
    Thread.sleep(forTimeInterval: 0.3)
    truth("kind=span shape=concurrent") {
      let group = DispatchGroup()
      for (index, (startMs, durationMs)) in [(0, 600), (100, 300), (200, 600)].enumerated() {
        group.enter()
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(startMs)) {
          let span = tracer.spanBuilder(spanName: "eval.span.concurrent.\(index)").startSpan()
          Thread.sleep(forTimeInterval: Double(durationMs) / 1000)
          span.end()
          group.leave()
        }
      }
      group.wait()
    }
    Thread.sleep(forTimeInterval: 1)
  }

  // MARK: Crash

  private static func runCrash() {
    Thread.sleep(forTimeInterval: 1)
    finish()
    Thread.sleep(forTimeInterval: 2)
    let crashType = TelemetryConfig.setting(crashTypeSetting).flatMap(CrashType.init(rawValue:)) ?? .badAccess
    sync()
    mark("crash type=\(crashType.rawValue)")
    crashType.trigger()
  }

  // MARK: Overhead tour

  /// A fixed workload for the overhead arms: UIKit pushes and pops, a sheet, eight requests and
  /// some idle time.
  private static func runTour() {
    // A continuous animation, so every frame needs a main-thread update and a missed one is a hitch.
    let animator = DispatchQueue.main.sync { MainActor.assumeIsolated { FrameAnimator() } }
    defer { DispatchQueue.main.sync { MainActor.assumeIsolated { animator.stop() } } }
    let flow = DispatchQueue.main.sync { MainActor.assumeIsolated { TourFlow() } }
    for step in 0 ..< 12 {
      DispatchQueue.main.sync { MainActor.assumeIsolated { flow.step(step) } }
      Thread.sleep(forTimeInterval: 0.8)
    }
    let group = DispatchGroup()
    for index in 0 ..< 8 {
      group.enter()
      let url = serverURL.appendingPathComponent("eval/bytes").appending(queryItems: [
        URLQueryItem(name: "n", value: "50000"), URLQueryItem(name: "delay_ms", value: "100"),
        URLQueryItem(name: "status", value: "200"), URLQueryItem(name: "i", value: "tour-\(index)"),
      ])
      URLSession.shared.dataTask(with: url) { _, _, _ in group.leave() }.resume()
    }
    group.wait()
    DispatchQueue.main.sync { MainActor.assumeIsolated { flow.finish() } }
    idle(seconds: 4)
  }
}

/// Moves a view a little on every display-link frame, so each frame needs a main-thread commit
/// and a stalled main thread shows up as a hitch.
@MainActor
final class FrameAnimator: NSObject {
  private var link: CADisplayLink?
  private let view = UIView(frame: CGRect(x: 0, y: 200, width: 40, height: 40))
  private var x: CGFloat = 0

  override init() {
    super.init()
    view.backgroundColor = .systemOrange
    keyWindow()?.addSubview(view)
    let link = CADisplayLink(target: self, selector: #selector(frame))
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  @objc private func frame() {
    x = (x + 4).truncatingRemainder(dividingBy: 300)
    view.frame.origin.x = x
  }

  func stop() {
    link?.invalidate()
    view.removeFromSuperview()
  }
}

@MainActor
final class TourFlow {
  private let navigation = UINavigationController(rootViewController: NavProbeListViewController())

  func step(_ index: Int) {
    InstrumentsEvalScenario.mark("tour step=\(index)")
    switch index {
    case 0:
      navigation.modalPresentationStyle = .fullScreen
      keyWindow()?.rootViewController?.present(navigation, animated: true)
    case 11:
      navigation.popToRootViewController(animated: true)
    default:
      if index.isMultiple(of: 3) {
        navigation.popViewController(animated: true)
      } else {
        let controller = index.isMultiple(of: 2) ? NavProbeAuthorViewController() : NavProbeDetailViewController()
        controller.view.backgroundColor = .systemBackground
        navigation.pushViewController(controller, animated: true)
      }
    }
  }

  func finish() {
    navigation.dismiss(animated: true)
  }
}

/// Set by the first memory warning after it is made.
nonisolated private final class MemoryWarningLatch: @unchecked Sendable {
  private let lock = NSLock()
  private var _isSet = false
  private var observer: NSObjectProtocol?

  init() {
    observer = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                      object: nil, queue: nil) { [weak self] _ in
      guard let self else { return }
      lock.withLock { self._isSet = true }
    }
  }

  deinit {
    observer.map(NotificationCenter.default.removeObserver)
  }

  var isSet: Bool { lock.withLock { _isSet } }
}

@MainActor
private func keyWindow() -> UIWindow? {
  UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
}

/// SplitMix64, so a seed gives the same order on every run.
struct SeededGenerator: RandomNumberGenerator {
  private var state: UInt64

  init(seed: UInt64) {
    state = seed
  }

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
