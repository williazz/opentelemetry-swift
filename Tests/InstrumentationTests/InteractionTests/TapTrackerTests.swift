/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import InteractionInstrumentation
import XCTest

final class TapTrackerTests: XCTestCase {
  func testTouchLiftedWithinSlopIsATap() {
    var tracker = TapTracker<Int>(slop: 10)
    tracker.began(1, x: 100, y: 100)

    XCTAssertTrue(tracker.ended(1, x: 106, y: 108))
    XCTAssertEqual(tracker.pendingCount, 0)
  }

  func testTouchLiftedBeyondSlopIsNotATap() {
    var tracker = TapTracker<Int>(slop: 10)
    tracker.began(1, x: 100, y: 100)

    XCTAssertFalse(tracker.ended(1, x: 108, y: 108))
  }

  func testCancelledTouchIsForgottenAndItsLiftIsNotATap() {
    var tracker = TapTracker<Int>(slop: 10)
    tracker.began(1, x: 100, y: 100)
    tracker.cancelled(1)

    XCTAssertEqual(tracker.pendingCount, 0)
    XCTAssertFalse(tracker.ended(1, x: 100, y: 100))
  }

  func testSimultaneousTouchesAreTrackedSeparately() {
    var tracker = TapTracker<Int>(slop: 10)
    tracker.began(1, x: 0, y: 0)
    tracker.began(2, x: 200, y: 200)

    XCTAssertTrue(tracker.ended(2, x: 201, y: 201))
    XCTAssertFalse(tracker.ended(1, x: 50, y: 0))
  }
}
