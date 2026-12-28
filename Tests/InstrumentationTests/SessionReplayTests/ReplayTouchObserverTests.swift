/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import InteractionInstrumentation
  import OpenTelemetrySdk
  @testable import SessionReplay
  import UIKit
  import XCTest

  final class ReplayTouchObserverTests: XCTestCase {
    private final class FakeTouch: UITouch {
      var fakePhase: UITouch.Phase = .began
      var point: CGPoint
      weak var fakeWindow: UIWindow?
      init(at point: CGPoint, in window: UIWindow) {
        self.point = point
        fakeWindow = window
        super.init()
      }

      override var phase: UITouch.Phase { fakePhase }
      override var window: UIWindow? { fakeWindow }
      override var view: UIView? { fakeWindow }
      override func location(in view: UIView?) -> CGPoint { point }
    }

    private final class FakeEvent: UIEvent {
      let touches: Set<UITouch>
      init(_ touches: Set<UITouch>) {
        self.touches = touches
        super.init()
      }

      override var type: UIEvent.EventType { .touches }
      override var allTouches: Set<UITouch>? { touches }
    }

    @MainActor
    private final class Recorded {
      var touches: [ReplayTouch] = []
      var clicks: [ReplayClick] = []
    }

    @MainActor
    private func tap(_ observer: ReplayTouchObserver, in window: UIWindow, at point: CGPoint) {
      let touch = FakeTouch(at: point, in: window)
      observer.handle(FakeEvent([touch]))
      touch.fakePhase = .ended
      observer.handle(FakeEvent([touch]))
    }

    @MainActor
    private func observer(_ recorded: Recorded) -> ReplayTouchObserver {
      ReplayTouchObserver(onTouches: { recorded.touches += $0 }, onClick: { recorded.clicks.append($0) }, suppresses: { _ in false })
    }

    @MainActor
    func testTapInAWatchedWindowRecordsTouchesAndAClick() {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      let recorded = Recorded()
      let observer = observer(recorded)
      defer { observer.stop() }
      observer.watch(window)

      tap(observer, in: window, at: CGPoint(x: 100, y: 200))

      XCTAssertEqual(recorded.touches.map(\.phase), [.down, .up])
      XCTAssertEqual(recorded.touches.first?.x, 100)
      XCTAssertEqual(recorded.touches.first?.y, 200)
      XCTAssertEqual(recorded.clicks.count, 1)
    }

    @MainActor
    func testTouchesInAWindowReplayDoesNotCaptureAreIgnored() {
      let watched = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      let other = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      let recorded = Recorded()
      let observer = observer(recorded)
      defer { observer.stop() }
      observer.watch(watched)

      tap(observer, in: other, at: CGPoint(x: 100, y: 200))

      XCTAssertTrue(recorded.touches.isEmpty)
      XCTAssertTrue(recorded.clicks.isEmpty)
    }

    @MainActor
    func testInteractionInstrumentationTakesOverClicksButNotTouches() {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      let recorded = Recorded()
      let observer = observer(recorded)
      defer { observer.stop() }
      observer.watch(window)
      let interaction = InteractionInstrumentation(loggerProvider: LoggerProviderBuilder().build())

      tap(observer, in: window, at: CGPoint(x: 100, y: 200))
      interaction.stop()
      tap(observer, in: window, at: CGPoint(x: 100, y: 200))

      XCTAssertEqual(recorded.touches.map(\.phase), [.down, .up, .down, .up])
      XCTAssertEqual(recorded.clicks.count, 1, "only the tap after Interaction stopped is replay's click")
    }
  }
#endif
