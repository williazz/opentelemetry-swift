/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Darwin
import Foundation
import OpenTelemetryApi

#if canImport(UIKit) && !os(watchOS)
  import QuartzCore
  import UIKit
#endif

/// Watches the main thread and reports what it finds.
///
/// Two threads do the work. The main thread's run loop observer marks when a pass of the run loop
/// starts and ends, which is what says a hang happened and how long it lasted. A watchdog thread
/// polls for a pass that is still running, and captures the main thread's stack trace while it is
/// still blocked -- the only time that trace exists. The same poll reports a hang that has lasted
/// `anrThreshold` as an ANR, and jitter the run loop observer has counted. Formatting the trace,
/// recording the span and reporting the ANR and jitter also happen on the watchdog thread.
///
/// `@unchecked Sendable`: `mainThread` is written on the main thread before the first poll is
/// scheduled, and read on the watchdog thread afterwards. `observer` and `lifecycleObservers` are
/// only touched on the main thread, and `timer` and `pendingANR` only on the watchdog queue.
/// All state the two threads share is in `HangDetector`, behind its lock.
final class AppHangWatchdog: @unchecked Sendable {
  private let configuration: AppHangInstrumentationConfiguration
  private let detector: HangDetector
  private let recorder: HangRecorder
  private let anrRecorder: ANRRecorder
  private let jitterRecorder: JitterRecorder
  private let jankWindow = JankWindow()
  private let jankRecorder: JankRecorder
  private let runLoopRecorder: RunLoopRecorder?
  private let stackTraceReader: MainThreadStackTraceReader
  private let queue: DispatchQueue
  /// Only touched on the watchdog queue.
  private let profiler: MainThreadProfiler?

  private var mainThread: MainThreadID = 0
  private var timer: DispatchSourceTimer?
  /// The ANR still stored because the main thread hasn't recovered from it.
  private var pendingANR: (startUptime: TimeInterval, uid: String)?
  /// The last ANR reported, for the `device.anr.recovered` event if the main thread recovers.
  private var reportedANR: (startUptime: TimeInterval, start: Date, uid: String)?
  private var observer: CFRunLoopObserver?
  private var lifecycleObservers: [NSObjectProtocol] = []
  #if canImport(UIKit) && !os(watchOS)
    /// Only touched on the main thread; `nil` unless `jitterHitchTimeRatio` is set.
    private var frameMonitor: FrameMonitor?
  #endif
  #if canImport(UIKit) && !os(watchOS) && !targetEnvironment(macCatalyst)
    /// Only touched on the main thread; an `UpdateLinkMonitor` where `UIUpdateLink` exists.
    private var updateMonitor: AnyObject?
    /// Only touched on the main thread; the update monitor's, told of each run loop sleep.
    private var updateTimings: UpdateTimings?
  #endif

  init(configuration: AppHangInstrumentationConfiguration,
       detector: HangDetector,
       recorder: HangRecorder,
       anrRecorder: ANRRecorder,
       jitterRecorder: JitterRecorder,
       jankRecorder: JankRecorder,
       stackTraceReader: MainThreadStackTraceReader,
       queue: DispatchQueue = DispatchQueue(label: AppHangInstrumentation.instrumentationScope,
                                            qos: .userInitiated),
       runLoopRecorder: RunLoopRecorder? = nil,
       makeProfiler: ((DispatchQueue) -> MainThreadProfiler)? = nil) {
    self.configuration = configuration
    self.detector = detector
    self.recorder = recorder
    self.anrRecorder = anrRecorder
    self.jitterRecorder = jitterRecorder
    self.jankRecorder = jankRecorder
    self.runLoopRecorder = runLoopRecorder
    self.stackTraceReader = stackTraceReader
    self.queue = queue
    profiler = makeProfiler?(queue)
  }

  /// Starts watching. The run loop observer must be added on the main thread, so a call from
  /// anywhere else is forwarded there.
  func start() {
    if Thread.isMainThread {
      startOnMainThread()
    } else {
      DispatchQueue.main.async { self.startOnMainThread() }
    }
  }

  /// Recording waits for the app to become active unless it is active already. During a launch
  /// `applicationState` reads `.background` or `.inactive`, and the main thread is busy bringing
  /// the app up: counting that as a hang would report one on every launch, and launch timing is
  /// the launch instrumentation's to measure. An app that installs the instrumentation later,
  /// when it is already active, records from here.
  private func startOnMainThread() {
    mainThread = MainThread.currentID()
    profiler?.prepareOnMainThread()
    if !isActive() {
      detector.enteredBackground()
    }
    observeRunLoop()
    observeLifecycle()
    monitorFrames()
    monitorUpdates()
    // Dispatched after `mainThread` is set, so the first poll already has a thread to capture.
    let mainThread = mainThread
    queue.async {
      self.anrRecorder.replayStored()
      self.profiler?.start(mainThread: mainThread)
      self.startPolling()
    }
  }

  /// Stops watching: the run loop observer, the poll timer and the lifecycle observers all go.
  /// Nothing in an app needs this -- hang detection lasts as long as the process -- so it is not
  /// public API. It exists so a test can leave the process as it found it, rather than leaving an
  /// observer behind that reports every later test that blocks the main thread as a hang.
  /// Call it on the main thread, where the observer was added.
  func stop() {
    if let observer {
      CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, CFRunLoopMode.commonModes)
      self.observer = nil
    }
    lifecycleObservers.forEach(NotificationCenter.default.removeObserver)
    lifecycleObservers = []
    #if canImport(UIKit) && !os(watchOS)
      MainActor.assumeIsolated { frameMonitor?.stop() }
      frameMonitor = nil
    #endif
    #if canImport(UIKit) && !os(watchOS) && !targetEnvironment(macCatalyst)
      if #available(iOS 18.0, tvOS 18.0, visionOS 2.0, *) {
        MainActor.assumeIsolated { (updateMonitor as? UpdateLinkMonitor)?.stop() }
      }
      updateMonitor = nil
      updateTimings = nil
    #endif
    queue.sync {
      timer?.cancel()
      timer = nil
      profiler?.stop()
    }
  }

  // MARK: - Main thread

  /// `afterWaiting` and `beforeWaiting` bracket the work of one pass of the run loop: the loop
  /// wakes, runs whatever it was woken for, and reports again as it goes back to sleep. The time
  /// between them is how long the main thread was unable to answer the user, which is what a
  /// hang is. A thread parked in `beforeWaiting` is idle, not hung, which is why a backgrounded
  /// or merely quiet app reports nothing.
  ///
  /// `commonModes` covers the tracking mode a scroll or a menu runs in, so a hang during a
  /// gesture is seen too.
  private func observeRunLoop() {
    let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
    let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
      guard let self else {
        return
      }
      if activity == .afterWaiting {
        detector.didWake()
      } else if let hang = detector.willSleep() {
        queue.async { self.recorder.record(hang) }
      }
      #if canImport(UIKit) && !os(watchOS) && !targetEnvironment(macCatalyst)
        if let updateTimings {
          if activity == .afterWaiting {
            updateTimings.didWake(at: CACurrentMediaTime())
          } else {
            updateTimings.willSleep(at: CACurrentMediaTime())
          }
        }
      #endif
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, CFRunLoopMode.commonModes)
    self.observer = observer
  }

  /// `didBecomeActive` as well as `willEnterForeground`, because a cold launch never posts
  /// `willEnterForeground`: it goes from background straight to active. An app that installed
  /// the instrumentation from `didFinishLaunching`, where `applicationState` still reads
  /// `.background`, would otherwise record nothing for the rest of the process.
  private func observeLifecycle() {
    #if canImport(UIKit) && !os(watchOS)
      lifecycleObservers = [
        observe(UIApplication.didEnterBackgroundNotification) { [weak self] in
          self?.detector.enteredBackground()
          self?.resetFrames()
          self?.pauseUpdates()
          self?.queue.async { self?.profiler?.flush() }
          self?.queue.async { self?.reportRunLoopIfDue() }
        },
        observe(UIApplication.willEnterForegroundNotification) { [weak self] in
          self?.detector.enteringForeground()
          self?.resetFrames()
        },
        observe(UIApplication.didBecomeActiveNotification) { [weak self] in
          self?.detector.enteringForeground()
          self?.resetFrames()
          self?.resumeUpdates()
        },
      ]
    #endif
  }

  /// Starts the display link that times frames for `jitterHitchTimeRatio`.
  private func monitorFrames() {
    #if canImport(UIKit) && !os(watchOS)
      guard configuration.jitterHitchTimeRatio != nil else {
        return
      }
      let detector = detector
      frameMonitor = MainActor.assumeIsolated {
        let monitor = FrameMonitor { detector.recordHitch(duration: $0) }
        monitor.start()
        return monitor
      }
    #endif
  }

  /// Starts timing UI updates for `app.jank`, on by default where `UIUpdateLink` exists. Hitches
  /// count from the app's first activation, or from now if it is active already.
  private func monitorUpdates() {
    #if canImport(UIKit) && !os(watchOS) && !targetEnvironment(macCatalyst)
      guard #available(iOS 18.0, tvOS 18.0, visionOS 2.0, *) else {
        return
      }
      let isActive = isActive()
      let jankWindow = jankWindow
      MainActor.assumeIsolated {
        let monitor = UpdateLinkMonitor(window: jankWindow)
        monitor.start()
        if isActive {
          monitor.resume()
        }
        self.updateMonitor = monitor
        self.updateTimings = monitor.timings
      }
    #endif
  }

  /// Leaving the foreground closes the open jank window, so its frames are reported before the
  /// app is suspended, and stops counting until the app is active again.
  private func pauseUpdates() {
    #if canImport(UIKit) && !os(watchOS) && !targetEnvironment(macCatalyst)
      guard #available(iOS 18.0, tvOS 18.0, visionOS 2.0, *), Thread.isMainThread else {
        return
      }
      MainActor.assumeIsolated { (updateMonitor as? UpdateLinkMonitor)?.pause() }
      if let jank = jankWindow.closeNow(now: CACurrentMediaTime()) {
        queue.async { self.jankRecorder.record(jank) }
      }
    #endif
  }

  private func resumeUpdates() {
    #if canImport(UIKit) && !os(watchOS) && !targetEnvironment(macCatalyst)
      guard #available(iOS 18.0, tvOS 18.0, visionOS 2.0, *), Thread.isMainThread else {
        return
      }
      MainActor.assumeIsolated { (updateMonitor as? UpdateLinkMonitor)?.resume() }
    #endif
  }

  /// UIKit posts the lifecycle notifications on the main thread, where the frame monitor lives.
  private func resetFrames() {
    #if canImport(UIKit) && !os(watchOS)
      guard Thread.isMainThread else {
        return
      }
      MainActor.assumeIsolated { frameMonitor?.reset() }
    #endif
  }

  private func observe(_ name: Notification.Name, handler: @escaping @Sendable () -> Void) -> NSObjectProtocol {
    NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in handler() }
  }

  /// Whether the app is active right now. Only readable on the main thread, and only on the
  /// platforms that have an application state; elsewhere the watchdog records from install.
  private func isActive() -> Bool {
    #if canImport(UIKit) && !os(watchOS)
      guard Thread.isMainThread else {
        return false
      }
      return MainActor.assumeIsolated {
        // `UIApplication.shared` is unavailable in app extensions, so look it up dynamically.
        let application = UIApplication.value(forKeyPath: #keyPath(UIApplication.shared)) as? UIApplication
        return application?.applicationState == .active
      }
    #else
      return true
    #endif
  }

  // MARK: - Watchdog thread

  private func startPolling() {
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + configuration.pollInterval,
                   repeating: configuration.pollInterval,
                   leeway: .milliseconds(10))
    timer.setEventHandler { [weak self] in
      self?.captureStackTraceIfHanging()
      self?.reportANRIfDue()
      self?.reportJitterIfDue()
      self?.reportJankIfDue()
      self?.profiler?.poll()
      self?.reportRunLoopIfDue()
    }
    timer.resume()
    self.timer = timer
  }

  /// Captures the main thread's stack trace if it has been busy for longer than
  /// `stackTraceThreshold`. The capture happens before the hang is known to be one, because by
  /// the time the run loop reports the hang the main thread has moved on and its stack is gone.
  private func captureStackTraceIfHanging() {
    guard let ongoing = detector.stackTraceIsDue() else {
      return
    }
    detector.record(stackTrace: stackTraceReader.capture(thread: mainThread), for: ongoing)
  }

  /// Reports the ongoing hang as an ANR once it has lasted `anrThreshold`, with a stack trace
  /// taken now, and deletes the stored ANR once the main thread has moved on from it, reporting
  /// how long it lasted as `device.anr.recovered`. The earlier trace is the fallback, for a
  /// capture that fails.
  private func reportANRIfDue() {
    if let pendingANR, !detector.isBusy(since: pendingANR.startUptime) {
      anrRecorder.recovered(uid: pendingANR.uid)
      self.pendingANR = nil
    }
    if let recovery = detector.recoveredANRIsDue(), let reportedANR, reportedANR.startUptime == recovery.startUptime {
      anrRecorder.recordRecovery(uid: reportedANR.uid, start: reportedANR.start, duration: recovery.duration)
      self.reportedANR = nil
    }
    guard let anr = detector.anrIsDue() else {
      return
    }
    let stackTrace = stackTraceReader.capture(thread: mainThread) ?? anr.stackTrace
    if let recorded = anrRecorder.record(anr, stackTrace: stackTrace) {
      reportedANR = (anr.startUptime, anr.start, recorded.uid)
      if recorded.isStored {
        pendingANR = (anr.startUptime, recorded.uid)
      }
    }
  }

  private func reportRunLoopIfDue() {
    guard let runLoopRecorder, let summary = detector.runLoopIsDue(period: Self.runLoopPeriod) else {
      return
    }
    runLoopRecorder.record(summary)
  }

  /// How long each `device.runloop` window lasts.
  static let runLoopPeriod: TimeInterval = 60

  private func reportJitterIfDue() {
    if let jitter = detector.jitterIsDue() {
      jitterRecorder.record(jitter)
    }
  }

  private func reportJankIfDue() {
    #if canImport(UIKit) && !os(watchOS) && !targetEnvironment(macCatalyst)
      if let jank = jankWindow.closeIfDue(now: CACurrentMediaTime()) {
        jankRecorder.record(jank)
      }
    #endif
  }
}
