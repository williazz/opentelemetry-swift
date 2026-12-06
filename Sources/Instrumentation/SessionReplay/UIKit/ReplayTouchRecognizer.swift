/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import UIKit
  import UIKit.UIGestureRecognizerSubclass

  /// Observes every touch in its window without recognizing, delaying or cancelling anything, so the
  /// app's own gestures behave exactly as without replay.
  final class ReplayTouchRecognizer: UIGestureRecognizer {
    static let moveInterval: TimeInterval = 0.05
    /// A touch that ends within this distance of where it began, in points, is a tap.
    static let tapSlop: CGFloat = 10
    private let onTouches: @MainActor ([ReplayTouch]) -> Void
    private let onClick: @MainActor (ReplayClick) -> Void
    private let suppresses: @MainActor (UIView?) -> Bool
    private var lastMove: TimeInterval = 0
    private var starts: [ObjectIdentifier: CGPoint] = [:]

    init(onTouches: @escaping @MainActor ([ReplayTouch]) -> Void, onClick: @escaping @MainActor (ReplayClick) -> Void,
         suppresses: @escaping @MainActor (UIView?) -> Bool) {
      self.onTouches = onTouches
      self.onClick = onClick
      self.suppresses = suppresses
      super.init(target: nil, action: nil)
      cancelsTouchesInView = false
      delaysTouchesBegan = false
      delaysTouchesEnded = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
      for touch in touches { starts[ObjectIdentifier(touch)] = touch.location(in: nil) }
      report(touches, phase: .down)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
      let now = ProcessInfo.processInfo.systemUptime
      guard now - lastMove >= Self.moveInterval else { return }
      lastMove = now
      report(touches, phase: .move)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
      report(touches, phase: .up)
      for touch in touches { reportClick(touch) }
      finishIfIdle(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
      report(touches, phase: .up)
      for touch in touches { starts[ObjectIdentifier(touch)] = nil }
      finishIfIdle(event)
    }

    override func reset() {
      super.reset()
      starts.removeAll()
    }

    /// Reports a touch that ended near where it began as a click, in screen pixels.
    private func reportClick(_ touch: UITouch) {
      guard let start = starts.removeValue(forKey: ObjectIdentifier(touch)), !suppresses(touch.view) else { return }
      let point = touch.location(in: nil)
      guard hypot(point.x - start.x, point.y - start.y) <= Self.tapSlop else { return }
      let origin = view?.frame.origin ?? .zero
      let scale = ((view as? UIWindow) ?? view?.window)?.screen.scale ?? 1
      onClick(ReplayClick(timestamp: Date(), x: Int(((point.x + origin.x) * scale).rounded()),
                          y: Int(((point.y + origin.y) * scale).rounded()), widgetId: Self.widgetId(of: touch.view)))
    }

    /// The accessibility identifier of the touched view, or of the control that contains it.
    private static func widgetId(of view: UIView?) -> String? {
      var control = view
      while let current = control, !(current is UIControl) { control = current.superview }
      return [view, control].lazy.compactMap { $0?.accessibilityIdentifier }.first { !$0.isEmpty }
    }

    private func finishIfIdle(_ event: UIEvent) {
      let active = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
      if !active { state = .failed }
    }

    private func report(_ touches: Set<UITouch>, phase: ReplayTouch.Phase) {
      let now = Date()
      let origin = view?.frame.origin ?? .zero
      let samples = touches.filter { !suppresses($0.view) }.map { touch -> ReplayTouch in
        let point = touch.location(in: nil)
        return ReplayTouch(timestamp: now, phase: phase, x: Double(point.x + origin.x), y: Double(point.y + origin.y))
      }
      if !samples.isEmpty { onTouches(samples) }
    }
  }
#endif
