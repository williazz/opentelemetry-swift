/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(UIKit) && !os(watchOS) && !targetEnvironment(macCatalyst)
  import QuartzCore
  import UIKit

  /// One window scene's update timing, shared by its update link's actions and the run loop sleeps
  /// that `UpdateTimings` reports. Only touched on the main thread.
  final class SceneUpdateTiming {
    var sequence = UpdateSequence()
    var updateStart: TimeInterval = 0
    var commitStart: TimeInterval?
  }

  /// The window scenes' update timing and whether hitches count, shared by the update links'
  /// actions. It hands the main run loop's sleeps to every scene's `UpdateSequence`: AppHang's run
  /// loop observer calls it, so timing updates adds no observer of its own. Only touched on the main
  /// thread.
  final class UpdateTimings: @unchecked Sendable {
    fileprivate var scenes: [SceneUpdateTiming] = []
    /// Hitches count only while the app is active, as hangs do: a launch or a return from the
    /// background is the launch instrumentation's to time.
    fileprivate var isCounting = false
    private var sleepStart: TimeInterval?

    /// The run loop is about to sleep at `time`, on the clock of the updates' model times.
    func willSleep(at time: TimeInterval) {
      sleepStart = time
    }

    /// The run loop woke at `time`.
    func didWake(at time: TimeInterval) {
      guard let start = sleepStart else {
        return
      }
      sleepStart = nil
      for scene in scenes {
        scene.sequence.mainThreadSlept(from: start, to: time)
      }
    }

    fileprivate func reset() {
      sleepStart = nil
      for scene in scenes {
        scene.sequence.reset()
      }
    }
  }

  /// Times each window scene's UI updates with a `UIUpdateLink` and adds the late frames to a
  /// `JankWindow`.
  ///
  /// The links leave `requiresContinuousUpdates` off, so they never ask for a frame: they ride the
  /// updates the app makes anyway, and an idle screen costs nothing and keeps its low refresh rate.
  /// `timings` must be told when the main run loop sleeps and wakes, which `UpdateSequence` needs to
  /// tell a frame held back from a screen with nothing to draw.
  @available(iOS 18.0, tvOS 18.0, visionOS 2.0, *)
  @MainActor
  final class UpdateLinkMonitor {
    private struct Scene {
      let link: UIUpdateLink
      let timing: SceneUpdateTiming
    }

    let timings = UpdateTimings()
    private let window: JankWindow
    private var scenes: [ObjectIdentifier: Scene] = [:]
    private var observers: [NSObjectProtocol] = []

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
    }

    func stop() {
      observers.forEach(NotificationCenter.default.removeObserver)
      observers = []
      scenes.values.forEach { $0.link.isEnabled = false }
      scenes = [:]
      timings.scenes = []
    }

    /// Starts counting hitches from the next update, which the app makes as it becomes active.
    func resume() {
      timings.reset()
      timings.isCounting = true
    }

    /// Stops counting hitches until `resume()`, as the app leaves the foreground.
    func pause() {
      timings.reset()
      timings.isCounting = false
    }

    private func attach(_ windowScene: UIWindowScene) {
      let id = ObjectIdentifier(windowScene)
      guard scenes[id] == nil else {
        return
      }
      let timing = SceneUpdateTiming()
      let link = UIUpdateLink(windowScene: windowScene)
      let window = window
      let timings = timings
      link.addAction(to: .beforeEventDispatch) { _, info in
        timing.updateStart = CACurrentMediaTime()
        let hitch = timing.sequence.updateBegan(modelTime: info.modelTime, deadline: info.completionDeadlineTime)
        guard timings.isCounting else {
          return
        }
        if let hitch {
          window.addHitch(hitch, at: info.modelTime)
        }
        window.addUpdate()
      }
      link.addAction(to: .beforeCATransactionCommit) { _, _ in
        timing.commitStart = CACurrentMediaTime()
      }
      link.addAction(to: .afterCATransactionCommit) { _, _ in
        guard let start = timing.commitStart else {
          return
        }
        let end = CACurrentMediaTime()
        timing.commitStart = nil
        timing.sequence.commitEnded(at: end, updateStart: timing.updateStart)
        if timings.isCounting {
          window.addCommit(duration: end - start)
        }
      }
      link.isEnabled = true
      scenes[id] = Scene(link: link, timing: timing)
      timings.scenes.append(timing)
    }

    private func detach(_ id: ObjectIdentifier) {
      guard let scene = scenes.removeValue(forKey: id) else {
        return
      }
      scene.link.isEnabled = false
      timings.scenes.removeAll { $0 === scene.timing }
    }
  }
#endif
