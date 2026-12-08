/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import Sessions
  import OpenTelemetryApi
  import UIKit

  public extension SessionReplayInstrumentation {
    /// Creates replay of the app's UIKit and SwiftUI windows. Call `start()` once the app has a
    /// window; capture pauses in the background and resumes with a full snapshot.
    @MainActor
    convenience init(config: SessionReplayConfig = .default,
                     loggerProvider: LoggerProvider = OpenTelemetry.instance.loggerProvider,
                     sessionManager: SessionManager? = nil) {
      ReplayTrace.appState = {
        guard pthread_main_np() != 0 else { return "" }
        return MainActor.assumeIsolated {
          switch UIApplication.shared.applicationState {
          case .active: "active"
          case .inactive: "inactive"
          case .background: "background"
          @unknown default: "unknown"
          }
        }
      }
      if ReplayTrace.shared != nil { FrameDropCounter.start() }
      let relay = TouchRelay()
      let source = UIKitCaptureSource(config: config, touches: { relay.forward($0) }, clicks: { relay.forward($0) })
      self.init(config: config, source: source, loggerProvider: loggerProvider, sessionManager: sessionManager)
      relay.instrumentation = self
      source.onChange = { [weak self] in self?.pipeline.changed() }
      #if canImport(WebKit)
        if let webViews = source.webViews {
          let pipeline = pipeline
          webViews.onBatch = { batch in pipeline.web(batch) }
          webViews.replaysSession = { pipeline.replaysSession }
          pipeline.onReplayStart = { [weak webViews] in webViews?.checkoutAll() }
        }
      #endif
      let center = NotificationCenter.default
      addObserver(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
        self?.pipeline.stop()
      })
      addObserver(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self, weak source] _ in
        self?.resume()
        #if canImport(WebKit)
          MainActor.assumeIsolated { source?.webViews?.checkoutAll() }
        #endif
      })
      addObserver(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak source] note in
        let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
        MainActor.assumeIsolated { source?.keyboardWillChange(to: frame) }
      })
      addObserver(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak source] _ in
        MainActor.assumeIsolated { source?.keyboardWillChange(to: nil) }
      })
    }
  }

  @MainActor
  private final class TouchRelay {
    weak var instrumentation: SessionReplayInstrumentation?
    func forward(_ touches: [ReplayTouch]) { instrumentation?.recordTouches(touches) }
    func forward(_ click: ReplayClick) { instrumentation?.recordClick(click) }
  }
#endif

#if os(iOS)
  @MainActor
  final class FrameDropCounter: NSObject {
    private static var running: FrameDropCounter?
    private var last: CFTimeInterval = 0

    static func start() {
      guard running == nil else { return }
      let counter = FrameDropCounter()
      running = counter
      CADisplayLink(target: counter, selector: #selector(tick(_:))).add(to: .main, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
      let interval = link.targetTimestamp - link.timestamp
      defer { last = link.timestamp }
      guard last > 0, interval > 0 else { return }
      let elapsed = (link.timestamp - last) / interval
      ReplayTrace.shared?.frame(missed: max(0, Int(elapsed.rounded()) - 1))
    }
  }
#endif
