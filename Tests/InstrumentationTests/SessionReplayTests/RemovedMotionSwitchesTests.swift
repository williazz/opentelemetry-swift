/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import UIKit
  import XCTest

  final class RemovedMotionSwitchesTests: XCTestCase {
    @MainActor
    private func record(_ config: SessionReplayConfig) -> (wireframes: [Wireframe], groups: Int, scrollSamples: Int) {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let scroll = UIScrollView(frame: window.bounds)
      scroll.contentSize = CGSize(width: 390, height: 2000)
      scroll.contentOffset = CGPoint(x: 0, y: 120)
      let label = UILabel(frame: CGRect(x: 20, y: 200, width: 300, height: 40))
      label.text = "Moving"
      scroll.addSubview(label)
      window.addSubview(scroll)
      window.layoutIfNeeded()
      let slide = CABasicAnimation(keyPath: "position.x")
      slide.fromValue = 0
      slide.toValue = 200
      slide.duration = 10
      label.layer.add(slide, forKey: "slide")
      let capture = UIKitCaptureSource(config: config, touches: { _ in }, clicks: { _ in })
        .capture(windows: [window], bounds: window.bounds, scale: 3)
      let frame = ReplayFrameBuilder.frame(timestamp: Date(timeIntervalSince1970: 1_700_000_000), viewport: capture.viewport,
                                           screen: nil, captured: capture.wireframes, privacy: config.privacy,
                                           maximumWireframes: config.maximumWireframes)
      return (frame.wireframes, capture.groups.count, capture.scrollSamples.count)
    }

    @available(*, deprecated)
    @MainActor
    func testOldMotionSwitchesStillCompileAndRecordLikeTheDefaults() {
      var config = SessionReplayConfig(privacy: ReplayPrivacy(text: .none), walksOnChange: true, capturesAnimations: true,
                                       samplesScrolling: true)
      config.walksOnChange = true
      config.capturesAnimations = true
      config.samplesScrolling = true

      let old = record(config)
      let defaults = record(SessionReplayConfig(privacy: ReplayPrivacy(text: .none)))

      XCTAssertFalse(config.walksOnChange || config.capturesAnimations || config.samplesScrolling)
      XCTAssertEqual(old.wireframes, defaults.wireframes)
      XCTAssertFalse(old.wireframes.isEmpty)
      XCTAssertEqual(old.groups, 0)
      XCTAssertEqual(old.scrollSamples, 0)
    }
  }
#endif
