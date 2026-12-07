/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import AppHang
import XCTest

final class FrameTimingTests: XCTestCase {
  private let interval = 1.0 / 60

  func testAFrameOnTimeIsNoHitch() {
    XCTAssertNil(FrameTiming.hitchTime(previousTimestamp: 10, timestamp: 10 + interval, expectedInterval: interval))
  }

  func testAFrameLessThanHalfAnIntervalLateIsNoHitch() {
    XCTAssertNil(FrameTiming.hitchTime(previousTimestamp: 10, timestamp: 10 + 1.4 * interval, expectedInterval: interval))
  }

  func testAMissedRefreshIsAHitchOfOneInterval() throws {
    let hitch = try XCTUnwrap(FrameTiming.hitchTime(previousTimestamp: 10, timestamp: 10 + 2 * interval,
                                                    expectedInterval: interval))

    XCTAssertEqual(hitch, interval, accuracy: 0.000_001)
  }

  func testHitchTimeIsTheDelayPastOneInterval() throws {
    let hitch = try XCTUnwrap(FrameTiming.hitchTime(previousTimestamp: 10, timestamp: 10 + 4 * interval,
                                                    expectedInterval: interval))

    XCTAssertEqual(hitch, 3 * interval, accuracy: 0.000_001)
  }

  func testNoIntervalIsNoHitch() {
    XCTAssertNil(FrameTiming.hitchTime(previousTimestamp: 10, timestamp: 11, expectedInterval: 0))
  }
}
