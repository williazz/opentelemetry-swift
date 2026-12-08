/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import UIKit
  import XCTest

  final class UIKitCaptureSourceTests: XCTestCase {
    @MainActor
    func testALayerAsLargeAsTheInfiniteRectIsSkippedButItsSublayersAreNot() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let unbounded = CALayer()
      unbounded.bounds = .infinite
      unbounded.backgroundColor = UIColor.gray.cgColor
      let card = CALayer()
      card.frame = CGRect(x: 20, y: 100, width: 200, height: 80)
      card.backgroundColor = UIColor.red.cgColor
      unbounded.addSublayer(card)
      window.layer.addSublayer(unbounded)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })

      let frames = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe.frame)

      XCTAssertTrue(frames.allSatisfy { abs($0.x) < 1e7 && abs($0.y) < 1e7 && $0.width < 1e7 && $0.height < 1e7 })
      XCTAssertTrue(frames.contains { $0.width == 200 && $0.height == 80 })
    }
    @MainActor
    func testTextCarriesItsFontWeight() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      for (index, weight) in [UIFont.Weight.regular, .semibold, .bold].enumerated() {
        let label = UILabel(frame: CGRect(x: 20, y: 100 + 40 * CGFloat(index), width: 300, height: 30))
        label.text = "Weight \(index)"
        label.font = .systemFont(ofSize: 17, weight: weight)
        window.addSubview(label)
      }
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none)), touches: { _ in }, clicks: { _ in })

      let texts = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.compactMap(\.wireframe.text)

      XCTAssertEqual(texts.map(\.value), ["Weight 0", "Weight 1", "Weight 2"])
      XCTAssertEqual(texts.map(\.weight), [nil, 600, 700])
    }

    @MainActor
    func testAnImageViewSendsTheFrameItsLayerShows() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let imageView = UIImageView(frame: CGRect(x: 20, y: 100, width: 120, height: 80))
      imageView.image = Self.bitmap(.red, CGSize(width: 60, height: 40))
      window.addSubview(imageView)
      imageView.layer.contents = Self.bitmap(.blue, CGSize(width: 30, height: 30)).cgImage
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(images: .content)), touches: { _ in }, clicks: { _ in })

      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      var wireframes = capture.wireframes
      let resources = capture.finish?(&wireframes) ?? []

      let resource = try XCTUnwrap(resources.first)
      XCTAssertEqual(resources.count, 1)
      XCTAssertEqual([resource.width, resource.height], [30, 30])
      XCTAssertEqual(wireframes.map(\.wireframe).first { $0.kind == .image }?.imageId, resource.id)
    }

    private static func bitmap(_ color: UIColor, _ size: CGSize) -> UIImage {
      UIGraphicsImageRenderer(size: size).image { context in
        color.setFill()
        context.fill(CGRect(origin: .zero, size: size))
      }
    }
  }
#endif
