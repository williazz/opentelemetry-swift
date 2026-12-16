/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(UIKit) && !os(watchOS) && !targetEnvironment(macCatalyst)
  import QuartzCore
  import UIKit

  /// Times each window scene's UI updates with a `UIUpdateLink` and adds the late frames to a
  /// `JankWindow`.
  ///
  /// The links leave `requiresContinuousUpdates` off, so they never ask for a frame: they ride the
  /// updates the app makes anyway, and an idle screen costs nothing and keeps its low refresh rate.
  /// A run loop observer records when the main thread sleeps, which `UpdateSequence` needs to tell
  /// a frame held back from a screen with nothing to draw.
  @available(iOS 18.0, tvOS 18.0, visionOS 2.0, *)
  @MainActor
  final class UpdateLinkMonitor {
    private final class SceneTiming {
      let link: UIUpdateLink
      var sequence = UpdateSequence()
      var updateStart: TimeInterval = 0
      var commitStart: TimeInterval?

      init(link: UIUpdateLink) {
        self.link = link
      }
    }

    private let window: JankWindow
    private var scenes: [ObjectIdentifier: SceneTiming] = [:]
    private var observers: [NSObjectProtocol] = []
    private var runLoopObserver: CFRunLoopObserver?
    private var sleepStart: TimeInterval?
    /// Hitches count only while the app is active, as hangs do: a launch or a return from the
    /// background is the launch instrumentation's to time.
    private var isCounting = false

    init(window: JankWindow) {
      self.window = window
    }

    func start() {
      let center = NotificationCenter.default
      observers = [
        center.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: nil) { [weak self] note in
          let scene = note.object as? UIWindowScene
          MainActor.assumeIsolated { scene.map { self?.attach($0) } }
        },
        center.addObserver(forName: UIScene.didDisconnectNotification, object: nil, queue: nil) { [weak self] note in
          let id = (note.object as? UIScene).map(ObjectIdentifier.init)
          MainActor.assumeIsolated { id.map { self?.detach($0) } }
        },
      ]
      // `UIApplication.shared` is unavailable in app extensions, so look it up dynamically.
      let application = UIApplication.value(forKeyPath: #keyPath(UIApplication.shared)) as? UIApplication
      application?.connectedScenes.compactMap { $0 as? UIWindowScene }.forEach(attach)
      observeSleep()
    }

    func stop() {
      observers.forEach(NotificationCenter.default.removeObserver)
      observers = []
      scenes.values.forEach { $0.link.isEnabled = false }
      scenes = [:]
      if let runLoopObserver {
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), runLoopObserver, CFRunLoopMode.commonModes)
        self.runLoopObserver = nil
      }
    }

    /// Starts counting hitches from the next update, which the app makes as it becomes active.
    func resume() {
      reset()
      isCounting = true
    }

    /// Stops counting hitches until `resume()`, as the app leaves the foreground.
    func pause() {
      reset()
      isCounting = false
    }

    /// Forgets every scene's last update, so the gap across a suspension isn't a hitch.
    private func reset() {
      scenes.values.forEach { $0.sequence.reset() }
      sleepStart = nil
    }

    private func attach(_ scene: UIWindowScene) {
      let id = ObjectIdentifier(scene)
      guard scenes[id] == nil else {
        return
      }
      let timing = SceneTiming(link: UIUpdateLink(windowScene: scene))
      timing.link.addAction(to: .beforeEventDispatch) { [weak self, weak timing] _, info in
        guard let self, let timing else {
          return
        }
        updateBegan(timing, info: info)
      }
      timing.link.addAction(to: .beforeCATransactionCommit) { [weak timing] _, _ in
        timing?.commitStart = CACurrentMediaTime()
      }
      timing.link.addAction(to: .afterCATransactionCommit) { [weak self, weak timing] _, info in
        guard let self, let timing, let start = timing.commitStart else {
          return
        }
        let end = CACurrentMediaTime()
        timing.commitStart = nil
        timing.sequence.commitEnded(at: end, deadline: info.completionDeadlineTime, updateStart: timing.updateStart)
        if isCounting {
          window.addCommit(duration: end - start)
        }
      }
      timing.link.isEnabled = true
      scenes[id] = timing
    }

    private func detach(_ id: ObjectIdentifier) {
      scenes.removeValue(forKey: id)?.link.isEnabled = false
    }

    private func updateBegan(_ timing: SceneTiming, info: UIUpdateInfo) {
      timing.updateStart = CACurrentMediaTime()
      let interval = info.completionDeadlineTime - info.modelTime
      let hitch = timing.sequence.updateBegan(modelTime: info.modelTime, frameInterval: interval)
      guard isCounting else {
        return
      }
      if let hitch {
        window.addHitch(hitch, at: info.modelTime)
      }
      window.addUpdate()
    }

    /// `beforeWaiting` to `afterWaiting` is a sleep of the main thread, read on the clock the
    /// updates' model times use.
    private func observeSleep() {
      let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.afterWaiting.rawValue
      let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, 0) { [weak self] _, activity in
        let now = CACurrentMediaTime()
        MainActor.assumeIsolated {
          guard let self else {
            return
          }
          if activity == .beforeWaiting {
            self.sleepStart = now
          } else if let start = self.sleepStart {
            self.sleepStart = nil
            self.scenes.values.forEach { $0.sequence.mainThreadSlept(from: start, to: now) }
          }
        }
      }
      CFRunLoopAddObserver(CFRunLoopGetMain(), observer, CFRunLoopMode.commonModes)
      runLoopObserver = observer
    }
  }
#endif
