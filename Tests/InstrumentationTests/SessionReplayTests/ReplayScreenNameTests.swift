/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
@testable import SessionReplay
import XCTest

final class ReplayScreenNameTests: XCTestCase {
  func testFollowsTheScreenInstrumentationsChangeNotification() {
    let center = NotificationCenter()
    let screenName = ReplayScreenName(center: center)
    XCTAssertNil(screenName.current)

    center.post(name: Notification.Name("ScreenTracker.ScreenChange"), object: "Settings")
    XCTAssertEqual(screenName.current, "Settings")

    center.post(name: Notification.Name("ScreenTracker.ScreenChange"), object: "Detail")
    XCTAssertEqual(screenName.current, "Detail")
  }

  func testIgnoresANotificationWithoutAName() {
    let center = NotificationCenter()
    let screenName = ReplayScreenName(center: center)
    center.post(name: Notification.Name("ScreenTracker.ScreenChange"), object: "Settings")

    center.post(name: Notification.Name("ScreenTracker.ScreenChange"), object: nil)

    XCTAssertEqual(screenName.current, "Settings")
  }
}
