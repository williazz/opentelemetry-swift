/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import SwiftUI
  import UIKit
  import XCTest

  final class TailTruncationTests: XCTestCase {
    private static let speakers = "Sebastian Aigner, Márton Braun, Ekaterina Petrova, Svetlana Isakova and Roman Elizarov"

    @MainActor
    private func texts(_ build: (UIWindow) -> Void) -> [[String: Any]] {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      build(window)
      let config = SessionReplayConfig(privacy: ReplayPrivacy(text: .none))
      let source = UIKitCaptureSource(config: config, touches: { _ in }, clicks: { _ in })
      var found: [[String: Any]] = []
      let deadline = Date().addingTimeInterval(10)
      while Date() < deadline, found.isEmpty {
        window.rootViewController?.view.setNeedsLayout()
        window.layoutIfNeeded()
        CATransaction.flush()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
        let built = ReplayFrameBuilder.frame(timestamp: Date(timeIntervalSince1970: 1_700_000_000), viewport: capture.viewport,
                                             screen: nil, captured: capture.wireframes, privacy: config.privacy,
                                             maximumWireframes: 1500)
        let json = ReplayEncoder.snapshot(built, stats: ReplayCaptureStats())
        let body = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        found = (body["wf"] as? [[String: Any]] ?? []).filter { ($0["t"] as? [String: Any])?["v"] != nil }
      }
      return found
    }

    private func assertSentWhole(_ wireframes: [[String: Any]], within width: Double, file: StaticString = #filePath, line: UInt = #line) {
      let speaker = wireframes.first { ($0["t"] as? [String: Any])?["v"] as? String == Self.speakers }
      guard let speaker, let text = speaker["t"] as? [String: Any], let frame = speaker["f"] as? [Double] else {
        return XCTFail("no wireframe carries the whole line: \(wireframes)", file: file, line: line)
      }
      XCTAssertNil(text["ln"], "a single line sends no line count", file: file, line: line)
      XCTAssertNil(text["tr"], "tail truncation, the default, sends no tr", file: file, line: line)
      XCTAssertLessThanOrEqual(frame[2], width, file: file, line: line)
    }

    @MainActor
    func testATailTruncatedUILabelSendsItsWholeLineInItsOwnFrame() {
      let sent = texts { window in
        let label = UILabel(frame: CGRect(x: 20, y: 100, width: 200, height: 22))
        label.text = Self.speakers
        window.addSubview(label)
      }
      assertSentWhole(sent, within: 200)
    }

    @MainActor
    func testATailTruncatedSwiftUITextSendsItsWholeLineInItsOwnFrame() {
      let sent = texts { window in
        window.rootViewController = UIHostingController(rootView: Text(Self.speakers).lineLimit(1).frame(width: 200))
      }
      assertSentWhole(sent, within: 200)
    }
  }
#endif
