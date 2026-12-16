/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// What the main thread's run loop and the watchdog thread agree about the hang in progress.
///
/// The main thread calls `didWake()` and `willSleep()` from a run loop observer, and
/// `recordHitch(duration:)` from a display link; the watchdog thread calls `stackTraceIsDue()`,
/// `record(stackTrace:for:)`, `anrIsDue()`, `isBusy(since:)` and `jitterIsDue()`. Every call
/// takes one uncontended mutex, so the two run loop calls add a lock, a comparison and, with
/// jitter on, a few additions to each pass of the main run loop.
final class HangDetector {
  /// A finished hang, ready to be recorded.
  struct Hang: Sendable {
    let start: Date
    let duration: TimeInterval
    let stackTrace: CapturedStackTrace?
  }

  /// A hang that has lasted `anrThreshold` and is still going on, ready to be reported as an ANR.
  struct ANR: Sendable {
    let start: Date
    /// Identifies the hang, so the watchdog can tell when the main thread has moved on from it.
    let startUptime: TimeInterval
    let duration: TimeInterval
    let stackTrace: CapturedStackTrace?
  }

  /// The main thread spent at least `jitterBusyRate` of `jitterPeriod` in passes too short to be
  /// hangs, or frames reached the display at least `jitterHitchTimeRatio` of it late, ready to be
  /// recorded.
  struct Jitter: Sendable {
    /// When the pass or the hitch that crossed the threshold ended.
    let end: Date
    let busyTime: TimeInterval
    let passCount: Int
    let hitchTime: TimeInterval
    let hitchCount: Int
    let busyRate: Double?
    let hitchTimeRatio: Double?
    let period: TimeInterval
  }

  /// The main thread is busy and the watchdog may capture its stack trace.
  struct OngoingHang {
    /// Identifies the hang, so a trace that arrives after it ended is dropped.
    let startUptime: TimeInterval
  }

  /// A hang reported as an ANR that has since ended.
  struct RecoveredANR: Equatable {
    /// The `ANR.startUptime` of the ANR it was reported as.
    let startUptime: TimeInterval
    /// The whole hang, from the start of the work to the end.
    let duration: TimeInterval
  }

  private struct Busy {
    let start: Date
    let startUptime: TimeInterval
    var stackTrace: CapturedStackTrace?
    var isCapturing: Bool = false
    var isANR: Bool = false
  }

  private let configuration: AppHangInstrumentationConfiguration
  private let clock: HangClock
  private let lock = NSLock()
  private var busy: Busy?
  /// Hangs are only recorded in the foreground. See `enteredBackground()`.
  private var isForeground: Bool
  /// `nil` while jitter is off.
  private var jitterWindow: JitterWindow?
  private var pendingJitter: Jitter?
  /// When the last jitter was found, so sustained jitter reports at most once per period.
  private var lastJitterUptime: TimeInterval?
  private var recoveredANR: RecoveredANR?
  /// Every foreground pass since the window began, for `device.runloop`.
  private var runLoopWindow: RunLoopWindow
  /// A window cut short by the app leaving the foreground, waiting for the watchdog.
  private var pendingRunLoop: RunLoopWindow.Summary?

  init(configuration: AppHangInstrumentationConfiguration,
       clock: HangClock = .system,
       isForeground: Bool = true) {
    self.configuration = configuration
    self.clock = clock
    self.isForeground = isForeground
    runLoopWindow = RunLoopWindow(start: clock.now(), startUptime: clock.uptime())
    if configuration.jitterBusyRate != nil || configuration.jitterHitchTimeRatio != nil {
      jitterWindow = JitterWindow(period: configuration.jitterPeriod)
    }
  }

  /// The main run loop woke and started work.
  func didWake() {
    let start = clock.now()
    let startUptime = clock.uptime()
    lock.withLock {
      guard isForeground else {
        busy = nil
        return
      }
      busy = Busy(start: start, startUptime: startUptime)
    }
  }

  /// The main run loop finished its work and is about to sleep. Returns the hang to record, if
  /// the work took longer than `hangThreshold` and was not already reported as an ANR; one that
  /// was is kept for `recoveredANRIsDue()` instead. Shorter work counts toward jitter.
  func willSleep() -> Hang? {
    let endUptime = clock.uptime()
    return lock.withLock { () -> Hang? in
      defer { busy = nil }
      guard let busy, isForeground else {
        return nil
      }
      let duration = endUptime - busy.startUptime
      runLoopWindow.add(duration: duration)
      guard !busy.isANR else {
        recoveredANR = RecoveredANR(startUptime: busy.startUptime, duration: duration)
        return nil
      }
      guard duration >= configuration.hangThreshold else {
        countTowardJitter(busy, duration: duration)
        return nil
      }
      return Hang(start: busy.start, duration: duration, stackTrace: busy.stackTrace)
    }
  }

  /// The hang the watchdog should capture a stack trace for, or `nil` when the main thread is
  /// responsive, the hang is still shorter than `stackTraceThreshold`, or its trace was already
  /// taken. The hang is marked as being captured, so one poll can't start a second capture while
  /// the first is still walking the stack.
  func stackTraceIsDue() -> OngoingHang? {
    let now = clock.uptime()
    return lock.withLock { () -> OngoingHang? in
      guard var busy, isForeground, busy.stackTrace == nil, !busy.isCapturing else {
        return nil
      }
      guard now - busy.startUptime >= configuration.resolvedStackTraceThreshold else {
        return nil
      }
      busy.isCapturing = true
      self.busy = busy
      return OngoingHang(startUptime: busy.startUptime)
    }
  }

  /// Attaches a captured stack trace to the hang it was taken during. A trace for a hang that has
  /// already ended is dropped, because it belongs to work the main thread has finished.
  func record(stackTrace: CapturedStackTrace?, for hang: OngoingHang) {
    lock.withLock {
      guard var busy, busy.startUptime == hang.startUptime else {
        return
      }
      busy.isCapturing = false
      busy.stackTrace = stackTrace
      self.busy = busy
    }
  }

  /// The last ANR the main thread recovered from, once; `nil` if none has since the last call.
  func recoveredANRIsDue() -> RecoveredANR? {
    lock.withLock { () -> RecoveredANR? in
      defer { recoveredANR = nil }
      return recoveredANR
    }
  }

  /// The hang to report as an ANR, or `nil` when ANRs are off, the main thread is responsive, the
  /// hang is still shorter than `anrThreshold`, or it was already reported. The hang is marked as
  /// an ANR, so `willSleep()` doesn't report it a second time as a hang if it ends.
  func anrIsDue() -> ANR? {
    guard let threshold = configuration.anrThreshold else {
      return nil
    }
    let now = clock.uptime()
    return lock.withLock { () -> ANR? in
      guard var busy, isForeground, !busy.isANR else {
        return nil
      }
      let duration = now - busy.startUptime
      guard duration >= threshold else {
        return nil
      }
      busy.isANR = true
      self.busy = busy
      return ANR(start: busy.start, startUptime: busy.startUptime, duration: duration, stackTrace: busy.stackTrace)
    }
  }

  /// Adds a pass too short to be a hang to the jitter window. Call while holding `lock`.
  private func countTowardJitter(_ busy: Busy, duration: TimeInterval) {
    let endUptime = busy.startUptime + duration
    jitterWindow?.add(from: busy.startUptime, to: endUptime)
    findJitter(end: busy.start.addingTimeInterval(duration), endUptime: endUptime)
  }

  /// A frame reached the display `duration` late, measured by the display link that just fired.
  /// A delay as long as a hang is left to the hang, as a pass that long is, and nothing is counted
  /// in the background.
  func recordHitch(duration: TimeInterval) {
    let end = clock.now()
    let endUptime = clock.uptime()
    lock.withLock {
      guard isForeground, configuration.jitterHitchTimeRatio != nil, duration < configuration.hangThreshold else {
        return
      }
      jitterWindow?.addHitch(from: endUptime - duration, to: endUptime)
      findJitter(end: end, endUptime: endUptime)
    }
  }

  /// Holds a `Jitter` for the watchdog once the window reaches either threshold, then empties the
  /// window. At most one is found per period, so sustained load reports about once per period
  /// however low the thresholds. Call while holding `lock`.
  private func findJitter(end: Date, endUptime: TimeInterval) {
    guard let window = jitterWindow else {
      return
    }
    let period = configuration.jitterPeriod
    if let lastJitterUptime, endUptime - lastJitterUptime < period {
      return
    }
    let isBusy = configuration.jitterBusyRate.map { window.busyTime >= $0 * period } ?? false
    let isHitching = configuration.jitterHitchTimeRatio.map { window.hitchTime >= $0 * period } ?? false
    guard isBusy || isHitching else {
      return
    }
    pendingJitter = Jitter(end: end,
                           busyTime: window.busyTime,
                           passCount: window.passCount,
                           hitchTime: window.hitchTime,
                           hitchCount: window.hitchCount,
                           busyRate: configuration.jitterBusyRate,
                           hitchTimeRatio: configuration.jitterHitchTimeRatio,
                           period: period)
    jitterWindow?.clear()
    lastJitterUptime = endUptime
  }

  /// The jitter to record, at most one per call, or `nil` when there is none.
  func jitterIsDue() -> Jitter? {
    lock.withLock {
      defer { pendingJitter = nil }
      return pendingJitter
    }
  }

  /// Whether the main thread is in the foreground and inside a pass of its run loop.
  func isInPass() -> Bool {
    lock.withLock { busy != nil }
  }

  /// How long the pass in progress has run, or `nil` between passes.
  func passDuration() -> TimeInterval? {
    let now = clock.uptime()
    return lock.withLock { busy.map { now - $0.startUptime } }
  }

  /// The window of run loop passes to record: one cut short by the app leaving the foreground,
  /// or the current one once it has lasted `period`, which then starts the next. `nil` when
  /// neither has a pass to report.
  func runLoopIsDue(period: TimeInterval) -> RunLoopWindow.Summary? {
    let now = clock.now()
    let nowUptime = clock.uptime()
    return lock.withLock { () -> RunLoopWindow.Summary? in
      if let pending = pendingRunLoop {
        pendingRunLoop = nil
        return pending
      }
      guard isForeground, nowUptime - runLoopWindow.startUptime >= period else {
        return nil
      }
      defer { runLoopWindow = RunLoopWindow(start: now, startUptime: nowUptime) }
      return runLoopWindow.summary(endUptime: nowUptime)
    }
  }

  /// Whether the main thread is still in the pass of its run loop that started at `startUptime`.
  func isBusy(since startUptime: TimeInterval) -> Bool {
    lock.withLock { busy?.startUptime == startUptime }
  }

  /// The app left the foreground. The system suspends a backgrounded app, which stops the main
  /// thread mid-run-loop-pass and would make the next `willSleep()` report everything from the
  /// suspension to the next activation as one hang. So the hang in progress is dropped and
  /// nothing is recorded until the app returns.
  func enteredBackground() {
    let nowUptime = clock.uptime()
    lock.withLock {
      if isForeground, let summary = runLoopWindow.summary(endUptime: nowUptime) {
        pendingRunLoop = summary
      }
      isForeground = false
      busy = nil
      jitterWindow?.clear()
    }
  }

  /// The app is returning to the foreground. The run loop pass that delivers the notification
  /// started while the app was still in the background, so it is not treated as a hang; the next
  /// `didWake()` starts the first one that can be.
  func enteringForeground() {
    let now = clock.now()
    let nowUptime = clock.uptime()
    lock.withLock {
      if !isForeground {
        runLoopWindow = RunLoopWindow(start: now, startUptime: nowUptime)
      }
      isForeground = true
      busy = nil
      jitterWindow?.clear()
    }
  }
}
