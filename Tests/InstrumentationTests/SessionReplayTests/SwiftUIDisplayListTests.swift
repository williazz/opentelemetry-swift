/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import SwiftUI
  import UIKit
  import XCTest

  final class SwiftUIDisplayListTests: XCTestCase {
    @MainActor
    func testReadsTextAndFramesFromHostingViewDisplayList() throws {
      let host = UIHostingController(rootView: VStack(spacing: 20) {
        Text("Replay title").font(.title)
        Text("Second line of body text")
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }

      var runs: [SwiftUIDisplayList.TextRun] = []
      let deadline = Date().addingTimeInterval(5)
      while runs.count < 2, Date() < deadline {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        runs = SwiftUIDisplayList.textRuns(in: host.view) ?? []
      }

      XCTAssertEqual(runs.map(\.text.string), ["Replay title", "Second line of body text"])
      let title = try XCTUnwrap(runs.first)
      XCTAssertGreaterThan(title.frame.width, 50)
      XCTAssertLessThan(title.frame.width, 390)
      XCTAssertGreaterThan(runs[1].frame.minY, title.frame.maxY)
    }

    @MainActor
    func testReturnsNilForPlainUIKitView() {
      XCTAssertNil(SwiftUIDisplayList.textRuns(in: UIView()))
    }
  }
#endif
