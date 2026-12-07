/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// What one walk of the view tree found. The walk fills it on the main thread; `finish`, when
/// set, runs afterwards on the capture queue to do slower work, such as hashing images.
public struct ReplayCapture: @unchecked Sendable {
  public var viewport: ReplayViewport
  public var screen: String?
  public var wireframes: [CapturedWireframe]
  /// Animations and scroll views that move wireframes listing them in `CapturedWireframe.groups`.
  public var groups: [CapturedGroup]
  /// Scroll offsets sampled since the previous capture.
  public var scrollSamples: [ReplayScrollSample]
  public var finish: ((inout [CapturedWireframe]) -> [ReplayResource])?
  /// Main-thread time the source spent outside walks since the previous capture, in microseconds.
  public var deferredMainThreadMicros: Int
  /// The longest of those main-thread turns, in microseconds.
  public var slowestDeferredMicros: Int

  public init(viewport: ReplayViewport, screen: String?, wireframes: [CapturedWireframe], groups: [CapturedGroup] = [],
              scrollSamples: [ReplayScrollSample] = [], finish: ((inout [CapturedWireframe]) -> [ReplayResource])? = nil,
              deferredMainThreadMicros: Int = 0, slowestDeferredMicros: Int = 0) {
    self.viewport = viewport
    self.screen = screen
    self.wireframes = wireframes
    self.groups = groups
    self.scrollSamples = scrollSamples
    self.finish = finish
    self.deferredMainThreadMicros = deferredMainThreadMicros
    self.slowestDeferredMicros = slowestDeferredMicros
  }
}

/// Walks the app's view tree on the main thread. Returns `nil` when there is nothing to capture,
/// as when no window is on screen.
@MainActor
public protocol ReplayCaptureSource: AnyObject {
  func capture() -> ReplayCapture?
}

/// Drives capture: walks on the main thread when the scheduler says so, then masks, culls, diffs,
/// encodes and emits on a serial background queue, so the main thread pays for the walk alone.
final class ReplayPipeline: @unchecked Sendable {
  let config: SessionReplayConfig
  let captureQueue: DispatchQueue
  private let source: ReplayCaptureSource
  private let recorder: ReplayRecorder
  private let uptime: @Sendable () -> TimeInterval
  private let currentScreenName: @Sendable () -> String?
  private let scheduleOnMain: @Sendable (TimeInterval, @escaping @Sendable @MainActor () -> Void) -> Void
  private let lock = NSLock()
  private var scheduler: ReplayScheduler
  private var generation = 0
  private var isRunning = false
  private var pendingCaptures = 0
  private var walkWaits = false
  static let maximumPendingCaptures = 2

  init(config: SessionReplayConfig, source: ReplayCaptureSource, logger: Logger,
       currentSession: @escaping @Sendable () -> ReplaySession?,
       currentScreenName: @escaping @Sendable () -> String? = { nil },
       captureQueue: DispatchQueue = DispatchQueue(label: "io.opentelemetry.sessionreplay.capture", qos: .utility),
       uptime: @escaping @Sendable () -> TimeInterval = ReplayPipeline.systemUptime,
       scheduleOnMain: @escaping @Sendable (TimeInterval, @escaping @Sendable @MainActor () -> Void) -> Void = ReplayPipeline.mainQueueSchedule) {
    self.config = config
    self.source = source
    self.captureQueue = captureQueue
    self.uptime = uptime
    self.currentScreenName = currentScreenName
    self.scheduleOnMain = scheduleOnMain
    recorder = ReplayRecorder(config: config, logger: logger, currentSession: currentSession)
    scheduler = ReplayScheduler(config: config, now: uptime())
  }

  @Sendable static func systemUptime() -> TimeInterval {
    Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
  }

  @Sendable static func mainQueueSchedule(after delay: TimeInterval, _ work: @escaping @Sendable @MainActor () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
      MainActor.assumeIsolated { work() }
    }
  }

  /// Starts walking on the main queue.
  func start() {
    lock.withLock { isRunning = true }
    ReplayStallProbe.shared?.watch(captureQueue: captureQueue)
    requestSnapshot()
    scheduleTick(after: 0)
  }

  func stop() {
    lock.withLock {
      isRunning = false
      generation += 1
    }
  }

  /// Records touches and brings the next walk forward.
  func touched(_ touches: [ReplayTouch]) {
    let now = uptime()
    let delay: TimeInterval? = lock.withLock {
      guard isRunning else { return nil }
      scheduler.touched(at: now)
      return scheduler.delay(from: now)
    }
    ReplayStallProbe.shared?.note("touch", (delay ?? -1) * 1000)
    captureQueue.async { [recorder] in recorder.addTouches(touches) }
    if let delay { scheduleTick(after: delay) }
  }

  /// Brings the next walk forward because a layer changed. Call it once per change burst: the
  /// capture source clears its flag when it walks.
  func changed() {
    let now = uptime()
    let delay: TimeInterval? = lock.withLock {
      guard isRunning, scheduler.changed(at: now) else { return nil }
      return scheduler.delay(from: now)
    }
    ReplayStallProbe.shared?.note("changed", (delay ?? -1) * 1000)
    if let delay { scheduleTick(after: delay) }
  }

  /// Emits a completed tap as a click event.
  func clicked(_ click: ReplayClick) {
    guard lock.withLock({ isRunning }) else { return }
    let screenName = currentScreenName()
    captureQueue.async { [recorder] in recorder.click(click, screenName: screenName) }
  }

  /// Makes the next record a full snapshot.
  func requestSnapshot() {
    captureQueue.async { [recorder] in recorder.requestSnapshot() }
  }

  /// Walks the view tree now, schedules the next walk, and hands the result to the capture queue.
  /// While `maximumPendingCaptures` captures wait on the queue, the walk waits for one to finish.
  @MainActor
  func walk() {
    let waits: Bool = lock.withLock {
      guard pendingCaptures < Self.maximumPendingCaptures else {
        walkWaits = true
        return true
      }
      pendingCaptures += 1
      return false
    }
    guard !waits else {
      ReplayStallProbe.shared?.note("waits")
      return
    }
    ReplayStallProbe.shared?.walkStarted()
    let cpuStart = ReplayStallProbe.shared == nil ? 0 : ReplayStallProbe.threadCPU()
    let start = uptime()
    let capture = source.capture()
    let duration = uptime() - start
    if let probe = ReplayStallProbe.shared {
      probe.note("walked", duration * 1000, (ReplayStallProbe.threadCPU() - cpuStart) * 1000)
      if duration > 0.02 { probe.slowWalk(ms: duration * 1000, cpuMs: (ReplayStallProbe.threadCPU() - cpuStart) * 1000) }
    }
    let micros = Int((duration * 1_000_000).rounded())
    let timestamp = Date()
    let screenName = currentScreenName()
    let next: TimeInterval? = lock.withLock {
      scheduler.walked(at: start, duration: duration)
      return isRunning ? scheduler.delay(from: uptime()) : nil
    }
    if let next { scheduleTick(after: next) }
    captureQueue.async { [self] in
      ReplayStallProbe.shared?.note("cqStart", (uptime() - start) * 1000)
      recorder.countWalk(mainThreadMicros: micros)
      if let capture { recorder.countDeferredWork(mainThreadMicros: capture.deferredMainThreadMicros, slowestMicros: capture.slowestDeferredMicros) }
      var changed = false
      if var capture {
        let resources = capture.finish?(&capture.wireframes) ?? []
        let frame = ReplayFrameBuilder.frame(timestamp: timestamp, viewport: capture.viewport, screen: capture.screen,
                                             captured: capture.wireframes, groups: capture.groups, privacy: config.privacy,
                                             maximumWireframes: config.maximumWireframes)
        recorder.addScrollSamples(capture.scrollSamples)
        changed = recorder.record(frame, resources: resources, screenName: screenName)
      }
      if !changed { recorder.flushTouches(at: timestamp) }
      let delay: TimeInterval? = lock.withLock {
        pendingCaptures -= 1
        let moved = scheduler.found(changed: changed, inWalkAt: start)
        let resumes = walkWaits
        walkWaits = false
        return isRunning && (moved || resumes) ? scheduler.delay(from: uptime()) : nil
      }
      ReplayStallProbe.shared?.note(changed ? "cqChanged" : "cqSame", (delay ?? -1) * 1000)
      if let delay { scheduleTick(after: delay) }
    }
  }

  private func scheduleTick(after delay: TimeInterval) {
    let token: Int = lock.withLock {
      generation += 1
      return generation
    }
    ReplayStallProbe.shared?.note("sched", delay * 1000, Double(token))
    scheduleOnMain(delay) { [weak self] in
      guard let self else { return }
      let shouldWalk = lock.withLock { isRunning && generation == token }
      ReplayStallProbe.shared?.note(shouldWalk ? "fire" : "stale", Double(token))
      if shouldWalk { walk() }
    }
  }
}
