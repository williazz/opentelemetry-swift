/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

#if os(iOS)
  import UIKit

  /// Emits a semantic-convention event for every tap: `app.widget.click` when the tap lands on a
  /// widget, and `app.screen.click` otherwise if `InteractionConfiguration.capturesScreenClicks` is on.
  ///
  /// A tap is a touch that lifts within `InteractionConfiguration.tapSlop` of where it went down.
  /// The widget is the smallest SwiftUI view marked with `interactionWidget(id:name:)` under the
  /// finger, else the nearest control, cell or view with a tap gesture recognizer above the touched
  /// view. Its `app.widget.id` is the marked id or its accessibility identifier, or a path from its
  /// screen when it has none.
  @MainActor
  public final class InteractionInstrumentation {
    public static let instrumentationScopeName = "io.opentelemetry.interaction"

    /// Whether an instance is recording taps, so other instrumentation that sees taps, such as
    /// session replay, leaves the click events to this module.
    public static var isRecording: Bool { recordingCount > 0 }
    private static var recordingCount = 0

    public let configuration: InteractionConfiguration
    private let emitter: TapEmitter
    private let queue = DispatchQueue(label: "io.opentelemetry.interaction.emit", qos: .utility)
    private var tracker: TapTracker<ObjectIdentifier>
    private var token: UIEventHook.Token?
    /// The view each touch went down on: SwiftUI clears `UITouch.view` before a button's touch-up.
    private var touchedViews: [ObjectIdentifier: WeakView] = [:]

    private struct WeakView {
      weak var view: UIView?
    }

    /// Starts recording taps. Recording stops when `stop()` is called.
    public init(configuration: InteractionConfiguration = InteractionConfiguration(),
                loggerProvider: any LoggerProvider = OpenTelemetry.instance.loggerProvider) {
      self.configuration = configuration
      emitter = TapEmitter(logger: loggerProvider.loggerBuilder(instrumentationScopeName: Self.instrumentationScopeName).build(),
                           configuration: configuration)
      tracker = TapTracker(slop: configuration.tapSlop)
      token = UIEventHook.addObserver { [weak self] event in self?.handle(event) }
      Self.recordingCount += 1
    }

    public func stop() {
      if let token {
        UIEventHook.removeObserver(token)
        Self.recordingCount -= 1
      }
      token = nil
    }

    private func handle(_ event: UIEvent) {
      guard event.type == .touches, let touches = event.allTouches else { return }
      for touch in touches {
        switch touch.phase {
        case .began:
          let point = touch.location(in: nil)
          tracker.began(ObjectIdentifier(touch), x: Double(point.x), y: Double(point.y))
          touchedViews[ObjectIdentifier(touch)] = WeakView(view: touch.view)
        case .ended:
          let point = touch.location(in: nil)
          let touchedView = touchedViews.removeValue(forKey: ObjectIdentifier(touch))?.view
          if tracker.ended(ObjectIdentifier(touch), x: Double(point.x), y: Double(point.y)) {
            record(touch, view: touch.view ?? touchedView, at: point)
          }
        case .cancelled:
          tracker.cancelled(ObjectIdentifier(touch))
          touchedViews.removeValue(forKey: ObjectIdentifier(touch))
        default:
          break
        }
      }
    }

    private func record(_ touch: UITouch, view: UIView?, at windowPoint: CGPoint) {
      guard let window = touch.window else { return }
      let screen = window.screen
      let screenPoint = window.convert(windowPoint, to: screen.coordinateSpace)
      let resolved = WidgetResolver.resolve(view: view, window: window, windowPoint: windowPoint)
      let tap = Tap(timestamp: Date(timeIntervalSinceNow: touch.timestamp - ProcessInfo.processInfo.systemUptime),
                    x: Int((screenPoint.x * screen.scale).rounded()),
                    y: Int((screenPoint.y * screen.scale).rounded()),
                    widget: resolved.widget,
                    screenId: resolved.screenId)
      let emitter = emitter
      queue.async { emitter.emit(tap) }
    }
  }
#endif
