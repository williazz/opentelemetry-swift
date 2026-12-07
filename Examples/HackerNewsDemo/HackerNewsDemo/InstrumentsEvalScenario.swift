/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
import OpenTelemetrySdk
import os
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
      case "signpost": runSignposts()
      case "crash": runCrash()
      case "crash-report": idle(seconds: 5)
      case "bgfg": idle(seconds: 18)
      case "tour": runTour()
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

// Diagnostic probe for REVL-48943: on each lifecycle notification, writes a `probe` signpost and
// starts a display link and a run-loop observer that log their first ticks, so the scorer can
// place every candidate first-frame boundary beside Apple's launch measurement.
enum LaunchProbe {
  static func wall() -> UInt64 { UInt64(Date().timeIntervalSince1970 * 1_000_000_000) }

  static func emit(_ label: String) {
    os_signpost(.event, log: InstrumentsEvalScenario.signpostLog, name: "probe", "%{public}@ wall=%{public}llu media=%{public}f", label, wall(), CACurrentMediaTime())
  }

  final class Ticker: NSObject {
    let label: String
    var count = 0
    var link: CADisplayLink?
    init(label: String) { self.label = label }
    @objc func tick(_ link: CADisplayLink) {
      count += 1
      let now = CACurrentMediaTime()
      os_signpost(.event, log: InstrumentsEvalScenario.signpostLog, name: "probe",
                  "tick from=%{public}@ n=%{public}d wall=%{public}llu media=%{public}f ts=%{public}f tts=%{public}f",
                  label, count, wall(), now, link.timestamp, link.targetTimestamp)
      if count >= 8 { link.invalidate(); self.link = nil }
    }
  }

  nonisolated(unsafe) static var tickers: [Ticker] = []

  static func startTicks(_ label: String) {
    let ticker = Ticker(label: label)
    let link = CADisplayLink(target: ticker, selector: #selector(Ticker.tick(_:)))
    ticker.link = link
    link.add(to: .main, forMode: .common)
    tickers.append(ticker)
    var turns = 0
    let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { observer, _ in
      turns += 1
      emit("beforeWaiting from=\(label) n=\(turns)")
      if turns >= 4, let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
  }

  /// Candidate end-of-first-commit callbacks, each armed when a notification is posted.
  static func armCommitCandidates(_ label: String) {
    DispatchQueue.main.async { emit("cand.mainAsync from=\(label)") }
    CATransaction.begin()
    CATransaction.setCompletionBlock { emit("cand.nestedCompletion from=\(label)") }
    CATransaction.commit()
    var seen = false
    let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.allActivities.rawValue, true, 0) { _, activity in
      guard !seen else { return }
      seen = true
      emit("cand.firstRunLoopActivity from=\(label) activity=\(activity.rawValue)")
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
  }

  static func install() {
    let names: [(Notification.Name, String)] = [
      (UIApplication.didFinishLaunchingNotification, "app.didFinishLaunching"),
      (UIApplication.willEnterForegroundNotification, "app.willEnterForeground"),
      (UIApplication.didBecomeActiveNotification, "app.didBecomeActive"),
      (UIApplication.willResignActiveNotification, "app.willResignActive"),
      (UIApplication.didEnterBackgroundNotification, "app.didEnterBackground"),
      (UIScene.willConnectNotification, "scene.willConnect"),
      (UIScene.willEnterForegroundNotification, "scene.willEnterForeground"),
      (UIScene.didActivateNotification, "scene.didActivate"),
      (UIScene.willDeactivateNotification, "scene.willDeactivate"),
      (UIScene.didEnterBackgroundNotification, "scene.didEnterBackground"),
    ]
    for (name, label) in names {
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
        emit(label)
        if label.contains("willEnterForeground") || label.contains("willConnect") || label.contains("didFinishLaunching") {
          armCommitCandidates(label)
        }
        if !label.contains("Background"), !label.contains("Resign"), !label.contains("Deactivate") {
          startTicks(label)
        }
      }
    }
    emit("probe.install")
    startTicks("probe.install")
  }
}
