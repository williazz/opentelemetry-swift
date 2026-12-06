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
    private let onTouches: @MainActor ([ReplayTouch]) -> Void
    private var lastMove: TimeInterval = 0

    init(onTouches: @escaping @MainActor ([ReplayTouch]) -> Void) {
      self.onTouches = onTouches
      super.init(target: nil, action: nil)
      cancelsTouchesInView = false
      delaysTouchesBegan = false
      delaysTouchesEnded = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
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
      finishIfIdle(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
      report(touches, phase: .up)
      finishIfIdle(event)
    }

    private func finishIfIdle(_ event: UIEvent) {
      let active = event.allTouches?.contains { $0.phase != .ended && $0.phase != .cancelled } ?? false
      if !active { state = .failed }
    }

    private func report(_ touches: Set<UITouch>, phase: ReplayTouch.Phase) {
      let now = Date()
      let origin = view?.frame.origin ?? .zero
      let samples = touches.map { touch -> ReplayTouch in
        let point = touch.location(in: nil)
        return ReplayTouch(timestamp: now, phase: phase, x: Double(point.x + origin.x), y: Double(point.y + origin.y))
      }
      onTouches(samples)
    }
  }
#endif
