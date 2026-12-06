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

      let runs = read(host)

      XCTAssertEqual(runs.texts.map(\.text.string), ["Replay title", "Second line of body text"])
      let title = try XCTUnwrap(runs.texts.first)
      XCTAssertGreaterThan(title.frame.width, 50)
      XCTAssertLessThan(title.frame.width, 390)
      XCTAssertGreaterThan(runs.texts[1].frame.minY, title.frame.maxY)
    }

    @MainActor
    func testReadThatExceedsItsTurnBudgetResumesInLaterTurns() {
      let host = UIHostingController(rootView: VStack(spacing: 8) {
        ForEach(0 ..< 12, id: \.self) { Text("Row \($0)") }
      })
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }

      let budget = SwiftUIDisplayList.readerTurnBudget
      SwiftUIDisplayList.readerTurnBudget = 0.000_001
      defer { SwiftUIDisplayList.readerTurnBudget = budget }
      _ = SwiftUIDisplayList.takeDeferredWork()

      let runs = read(host, until: 12)

      XCTAssertEqual(runs.texts.map(\.text.string), (0 ..< 12).map { "Row \($0)" })
      XCTAssertGreaterThan(SwiftUIDisplayList.takeDeferredWork().turns, 12)
    }

    @MainActor
    func testReadsRunAfterTheCallAndReportChangedText() {
      let host = UIHostingController(rootView: FirstReadProbe())
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.rootViewController = host
      window.isHidden = false
      defer { window.isHidden = true }
      host.view.layoutIfNeeded()
      CATransaction.flush()
      _ = SwiftUIDisplayList.takeDeferredWork()
      var changes = 0
      let onRunsChanged = SwiftUIDisplayList.onRunsChanged
      SwiftUIDisplayList.onRunsChanged = { changes += 1 }
      defer { SwiftUIDisplayList.onRunsChanged = onRunsChanged }

      let first = SwiftUIDisplayList.textRuns(in: host.view)
      let runs = read(host, until: 1)

      XCTAssertNil(first)
      XCTAssertEqual(runs.texts.map(\.text.string), ["Deferred probe"])
      XCTAssertGreaterThanOrEqual(changes, 1)
      XCTAssertGreaterThan(SwiftUIDisplayList.takeDeferredWork().micros, 0)
    }

    @MainActor
    func testReturnsNilForPlainUIKitView() {
      XCTAssertNil(SwiftUIDisplayList.textRuns(in: UIView()))
    }

    @MainActor
    private func read(_ host: UIViewController, until count: Int = 2) -> (texts: [SwiftUIDisplayList.TextRun], calls: Int) {
      var runs: [SwiftUIDisplayList.TextRun] = []
      var calls = 0
      let deadline = Date().addingTimeInterval(5)
      while runs.count < count, Date() < deadline {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        runs = SwiftUIDisplayList.textRuns(in: host.view) ?? []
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
