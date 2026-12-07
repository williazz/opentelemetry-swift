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

      let runs = read(host, budgetPerCall: 1)

      XCTAssertEqual(runs.texts.map(\.text.string), ["Replay title", "Second line of body text"])
      let title = try XCTUnwrap(runs.texts.first)
      XCTAssertGreaterThan(title.frame.width, 50)
      XCTAssertLessThan(title.frame.width, 390)
      XCTAssertGreaterThan(runs.texts[1].frame.minY, title.frame.maxY)
    }

    @MainActor
    func testReadThatExceedsItsBudgetResumesOnLaterCalls() {
      let host = UIHostingController(rootView: VStack(spacing: 8) {
        ForEach(0 ..< 12, id: \.self) { Text("Row \($0)") }
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }

      let runs = read(host, budgetPerCall: 0.000_001, until: 12)

      XCTAssertEqual(runs.texts.map(\.text.string), (0 ..< 12).map { "Row \($0)" })
      XCTAssertGreaterThan(runs.calls, 2)
    }

    @MainActor
    func testTextInAScrollViewFollowsItsScrollPosition() throws {
      let host = UIHostingController(rootView: ScrollView {
        VStack(spacing: 20) {
          Text("Scrolled title").font(.title)
          ForEach(0 ..< 40, id: \.self) { Text("Row \($0)") }
        }
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      host.additionalSafeAreaInsets = UIEdgeInsets(top: 62, left: 0, bottom: 0, right: 0)
      let title = try XCTUnwrap(read(host, budgetPerCall: 1, until: 41).texts.first { $0.text.string == "Scrolled title" })
      let scrollView = try XCTUnwrap(scrollViews(in: host.view).first)
      let before = title.frame(in: host.view)
      XCTAssertGreaterThan(scrollView.adjustedContentInset.top, 0)
      XCTAssertEqual(before.minY, title.frame.minY + scrollView.adjustedContentInset.top, accuracy: 0.5,
                     "text sits below the scroll view's top inset, which the display list does not carry")

      scrollView.contentOffset.y += 100

      XCTAssertEqual(title.frame(in: host.view).minY, before.minY - 100, accuracy: 0.5)
      XCTAssertEqual(title.frame(in: host.view).minX, before.minX, accuracy: 0.5)
    }

    @MainActor
    func testReturnsNilForPlainUIKitView() {
      var budget: TimeInterval = 1
      XCTAssertNil(SwiftUIDisplayList.textRuns(in: UIView(), budget: &budget))
    }

    @MainActor
    private func scrollViews(in view: UIView) -> [UIScrollView] {
      view.subviews.flatMap { ($0 as? UIScrollView).map { [$0] } ?? scrollViews(in: $0) }
    }

    @MainActor
    private func read(_ host: UIViewController, budgetPerCall: TimeInterval, until count: Int = 2) -> (texts: [SwiftUIDisplayList.TextRun], calls: Int) {
      var runs: [SwiftUIDisplayList.TextRun] = []
      var calls = 0
      let deadline = Date().addingTimeInterval(5)
      while runs.count < count, Date() < deadline {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        var budget = budgetPerCall
        runs = SwiftUIDisplayList.textRuns(in: host.view, budget: &budget) ?? []
        calls += 1
      }
      return (runs, calls)
    }
  }
#endif
