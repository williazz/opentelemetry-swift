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
    func testFirstReadOfANewHostTypeRunsInDeferredTurns() {
      let host = UIHostingController(rootView: FirstReadProbe())
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      host.view.layoutIfNeeded()
      CATransaction.flush()
      _ = SwiftUIDisplayList.takeDeferredWork()

      var budget: TimeInterval = 1
      let first = SwiftUIDisplayList.textRuns(in: host.view, budget: &budget)
      let runs = read(host, budgetPerCall: 1, until: 1)

      XCTAssertNil(first)
      XCTAssertEqual(runs.texts.map(\.text.string), ["Deferred probe"])
      XCTAssertGreaterThan(SwiftUIDisplayList.takeDeferredWork().micros, 0)
    }

    @MainActor
    func testReturnsNilForPlainUIKitView() {
      var budget: TimeInterval = 1
      XCTAssertNil(SwiftUIDisplayList.textRuns(in: UIView(), budget: &budget))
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

  private struct FirstReadProbe: View {
    var body: some View {
      Text("Deferred probe")
    }
  }
#endif
