/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Darwin
import Foundation
import InstrumentationSemanticConventions
import OpenTelemetryApi

/// Samples the main thread's stack while it works, and reports a minute of samples as one
/// `device.profile` log event: a production counterpart to Instruments' Time Profiler for the
/// thread the user waits on.
///
/// Sampling runs only while the main thread is inside a pass of its run loop, and samples a pass
/// only once it has run `minimumPassDuration`, a 60 Hz frame. The watchdog's
/// poll, every `pollInterval`, starts it when it finds a pass in progress, and it stops itself
/// after `idleTicksBeforeStopping` samples in a row find the main thread idle, so an app that
/// waits for input costs nothing beyond the poll the watchdog already runs. Each sample reads the
/// thread's run state, then suspends it just long enough to walk its stack, with the same reader
/// a hang's stack trace uses. A sample is `running` when the thread was on a CPU or ready for
/// one, which is what Time Profiler counts, and `blocked` when it was waiting inside the pass,
/// which only a wall-clock sampler such as Instruments' Sampler sees. Stacks are walked by frame
/// pointer, with `FramePointerSampler`, which needs no KSCrash.
///
/// Everything here runs on the watchdog queue.
final class MainThreadProfiler {
  static let eventName = "device.profile"

  struct Settings {
    var sampleInterval: TimeInterval = 0.01
    var window: TimeInterval = 60
    /// Windows with fewer samples are dropped: under this, the main thread was busy for less
    /// than a tenth of a second, and a profile of it says little.
    var minimumSamples = 10
    var idleTicksBeforeStopping = 20
    /// Passes shorter than this aren't sampled: one 60 Hz frame. Suspending the main thread in a
    /// pass that can still make its frame costs frames, and a pass this long has missed it.
    var minimumPassDuration: TimeInterval = 0.016
    var maxNodes = 4000
    var maxFrames = 128
    var byteBudget = 8000
  }

  private let settings: Settings
  private let scope: String
  private let detector: HangDetector
  private let sampler: FramePointerSampler
  private let queue: DispatchQueue
  private let clock: HangClock
  private let isTraced: () -> Bool
  private let recordsWhileTraced: Bool

  private var mainThread: MainThreadID = 0
  private var timer: DispatchSourceTimer?
  private var idleTicks = 0
  private var tree: ProfileTree
  private var windowStart: Date
  private var windowStartUptime: TimeInterval
  private var windowStartCPUTime: TimeInterval?

  init(settings: Settings = Settings(),
       scope: String,
       detector: HangDetector,
       queue: DispatchQueue,
       clock: HangClock = .system,
       isTraced: @escaping () -> Bool,
       recordsWhileTraced: Bool) {
    self.settings = settings
    self.scope = scope
    self.detector = detector
    sampler = FramePointerSampler(maxFrames: settings.maxFrames)
    self.queue = queue
    self.clock = clock
    self.isTraced = isTraced
    self.recordsWhileTraced = recordsWhileTraced
    tree = ProfileTree(maxNodes: settings.maxNodes)
    windowStart = clock.now()
    windowStartUptime = clock.uptime()
  }

  var logger: Logger {
    OpenTelemetry.instance.loggerProvider.get(instrumentationScopeName: scope)
  }

  /// Reads the main thread's stack bounds. Call on the main thread.
  func prepareOnMainThread() {
    sampler.readStackBounds()
  }

  /// Starts the first window. Call on the watchdog queue once the main thread's port is known.
  func start(mainThread: MainThreadID) {
    self.mainThread = mainThread
    resetWindow()
  }

  /// Called from the watchdog's poll. Emits the window once it has run its length, and starts
  /// sampling if the main thread is working.
  func poll() {
    guard mainThread != 0 else {
      return
    }
    if clock.uptime() - windowStartUptime >= settings.window {
      flush()
    }
    if timer == nil, detector.isInPass() {
      startSampling()
    }
  }

  /// Emits what the window holds, and starts a new one. Called when the window is full and when
  /// the app leaves the foreground, where it may be suspended or killed with no warning.
  func flush() {
    guard mainThread != 0 else {
      return
    }
    defer { resetWindow() }
    guard tree.sampleCount >= settings.minimumSamples, recordsWhileTraced || !isTraced() else {
      return
    }
    let end = clock.uptime()
    let encoded = tree.encoded(byteBudget: settings.byteBudget, resolve: ImageResolver.resolve)
    typealias Device = FederatedSemanticConventions.Device
    var attributes: [String: AttributeValue] = [
      Device.profilePeriod.rawValue: .double(end - windowStartUptime),
      Device.profileSampleInterval.rawValue: .double(settings.sampleInterval),
      Device.profileRunningSampleCount.rawValue: .int(tree.runningCount),
      Device.profileBlockedSampleCount.rawValue: .int(tree.blockedCount),
      Device.profileNodes.rawValue: .string(encoded.nodes),
      Device.profileImages.rawValue: .string(encoded.images),
      Device.profileTruncated.rawValue: .bool(encoded.isTruncated),
    ]
    if let startCPU = windowStartCPUTime, let endCPU = Self.threadInfo(mainThread)?.cpuTime, endCPU >= startCPU {
      attributes[Device.profileCpuTime.rawValue] = .double(endCPU - startCPU)
    }
    logger.logRecordBuilder()
      .setEventName(Self.eventName)
      .setTimestamp(windowStart)
      .setAttributes(attributes)
      .emit()
  }

  /// Stops sampling for good. Only tests need it.
  func stop() {
    timer?.cancel()
    timer = nil
  }

  private func resetWindow() {
    tree = ProfileTree(maxNodes: settings.maxNodes)
    windowStart = clock.now()
    windowStartUptime = clock.uptime()
    windowStartCPUTime = Self.threadInfo(mainThread)?.cpuTime
  }

  private func startSampling() {
    idleTicks = 0
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + settings.sampleInterval,
                   repeating: settings.sampleInterval,
                   leeway: .milliseconds(1))
    timer.setEventHandler { [weak self] in self?.sample() }
    timer.resume()
    self.timer = timer
  }

  private func sample() {
    guard let passDuration = detector.passDuration() else {
      idleTicks += 1
      if idleTicks >= settings.idleTicksBeforeStopping {
        stop()
      }
      return
    }
    idleTicks = 0
    guard passDuration >= settings.minimumPassDuration, let info = Self.threadInfo(mainThread) else {
      return
    }
    guard let addresses = sampler.sample(thread: mainThread) else {
      return
    }
    tree.add(addresses: addresses, isRunning: info.isRunning)
  }

  struct ThreadInfo {
    let isRunning: Bool
    let cpuTime: TimeInterval
  }

  /// The thread's run state and its CPU time so far, from `thread_info`, which reads them without
  /// stopping the thread.
  static func threadInfo(_ thread: MainThreadID) -> ThreadInfo? {
    guard thread != 0 else {
      return nil
    }
    var info = thread_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        thread_info(thread, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else {
      return nil
    }
    let cpuTime = Double(info.user_time.seconds + info.system_time.seconds)
      + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000_000
    return ThreadInfo(isRunning: info.run_state == TH_STATE_RUNNING, cpuTime: cpuTime)
  }
}
