/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import InteractionInstrumentation
  import UIKit

  /// Observes every touch in the windows replay captures, through `UIEventHook` before the app
  /// receives it, so the app's own gestures behave exactly as without replay.
  @MainActor
  final class ReplayTouchObserver {
    static let moveInterval: TimeInterval = 0.05
    /// A touch that ends within this distance of where it began, in points, is a tap.
    static let tapSlop: CGFloat = 10
    private let onTouches: @MainActor ([ReplayTouch]) -> Void
    private let onClick: @MainActor (ReplayClick) -> Void
    private let suppresses: @MainActor (UIView?) -> Bool
    private let windows = NSHashTable<UIWindow>.weakObjects()
    private var lastMove: TimeInterval = 0
    private var starts: [ObjectIdentifier: CGPoint] = [:]
    private var token: UIEventHook.Token?

    init(onTouches: @escaping @MainActor ([ReplayTouch]) -> Void, onClick: @escaping @MainActor (ReplayClick) -> Void,
         suppresses: @escaping @MainActor (UIView?) -> Bool) {
      self.onTouches = onTouches
      self.onClick = onClick
      self.suppresses = suppresses
      token = UIEventHook.addObserver { [weak self] event in self?.handle(event) }
    }

    /// Records touches in `window` from now on.
    func watch(_ window: UIWindow) {
      windows.add(window)
    }

    func stop() {
      if let token { UIEventHook.removeObserver(token) }
      token = nil
    }

    func handle(_ event: UIEvent) {
      guard event.type == .touches, let all = event.allTouches else { return }
      let touches = all.filter { $0.window.map(windows.contains) ?? false }
      let began = touches.filter { $0.phase == .began }
      let moved = touches.filter { $0.phase == .moved }
      let ended = touches.filter { $0.phase == .ended }
      let cancelled = touches.filter { $0.phase == .cancelled }
      if !began.isEmpty {
        for touch in began { starts[ObjectIdentifier(touch)] = touch.location(in: nil) }
        report(began, phase: .down)
      }
      if !moved.isEmpty {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastMove >= Self.moveInterval {
          lastMove = now
          report(moved, phase: .move)
        }
      }
      if !ended.isEmpty {
        report(ended, phase: .up)
        for touch in ended { reportClick(touch) }
      }
      if !cancelled.isEmpty {
        report(cancelled, phase: .up)
        for touch in cancelled { starts[ObjectIdentifier(touch)] = nil }
      }
    }

    /// Reports a touch that ended near where it began as a click, in screen pixels, unless the
    /// Interaction instrumentation is recording taps itself.
    private func reportClick(_ touch: UITouch) {
      guard let start = starts.removeValue(forKey: ObjectIdentifier(touch)), !suppresses(touch.view),
            !InteractionInstrumentation.isRecording else { return }
      let point = touch.location(in: nil)
      guard hypot(point.x - start.x, point.y - start.y) <= Self.tapSlop else { return }
      let origin = touch.window?.frame.origin ?? .zero
      let scale = touch.window?.screen.scale ?? 1
      onClick(ReplayClick(timestamp: Date(), x: Int(((point.x + origin.x) * scale).rounded()),
                          y: Int(((point.y + origin.y) * scale).rounded()), widgetId: Self.widgetId(of: touch.view)))
    }

    /// The accessibility identifier of the touched view, or of the control that contains it.
    private static func widgetId(of view: UIView?) -> String? {
      var control = view
      while let current = control, !(current is UIControl) { control = current.superview }
      return [view, control].lazy.compactMap { $0?.accessibilityIdentifier }.first { !$0.isEmpty }
    }

    private func report(_ touches: Set<UITouch>, phase: ReplayTouch.Phase) {
      let now = Date()
      let samples = touches.filter { !suppresses($0.view) }.map { touch -> ReplayTouch in
        let point = touch.location(in: nil)
        let origin = touch.window?.frame.origin ?? .zero
        return ReplayTouch(timestamp: now, phase: phase, x: Double(point.x + origin.x), y: Double(point.y + origin.y))
      }
      if !samples.isEmpty { onTouches(samples) }
    }
  }
#endif
