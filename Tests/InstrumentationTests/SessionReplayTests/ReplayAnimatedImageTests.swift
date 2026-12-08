/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import CryptoKit
  @testable import SessionReplay
  import UIKit
  import XCTest

  private final class AnimatedImage: UIImage {
    @objc var animatedImageData: Data?
    @objc var animatedImageFrameCount: UInt = 10

    @objc(animatedImageDurationAtIndex:)
    func animatedImageDuration(at index: UInt) -> TimeInterval { 0.08 }
  }

  private final class AnimatedImageView: UIImageView {
    @objc var currentFrameIndex: UInt = 0
    @objc var sd_imageURL: URL?
    override var isAnimating: Bool { true }
  }

  final class ReplayAnimatedImageTests: XCTestCase {
    private let gif = Data("GIF89a".utf8) + Data(repeating: 7, count: 32)

    @MainActor
    private func animated(frame: UInt, url: String? = nil) -> AnimatedImageView {
      let pixel = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
        UIColor.blue.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
      }
      let image = AnimatedImage(cgImage: pixel.cgImage!)
      image.animatedImageData = gif
      let view = AnimatedImageView(image: image)
      view.currentFrameIndex = frame
      view.sd_imageURL = url.flatMap(URL.init(string:))
      return view
    }

    @MainActor
    func testAnAnimatedImageViewSendsItsHashUrlAndLoopStartAndAStillImageSendsNone() throws {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      let rock = animated(frame: 2, url: "https://example.org/rock.gif?w=320")
      rock.frame = CGRect(x: 20, y: 100, width: 160, height: 160)
      let still = UIImageView(image: rock.image?.cgImage.map { UIImage(cgImage: $0) })
      still.frame = CGRect(x: 20, y: 300, width: 40, height: 40)
      window.addSubview(rock)
      window.addSubview(still)
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(text: .none, images: .content)),
                                      touches: { _ in }, clicks: { _ in })

      let before = Int64(Date().timeIntervalSince1970 * 1000)
      var capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      let after = Int64(Date().timeIntervalSince1970 * 1000) + 1
      _ = capture.finish?(&capture.wireframes)

      let images = capture.wireframes.map(\.wireframe).filter { $0.kind == .image }
      let asset = try XCTUnwrap(images.first { $0.frame.y == 100 }?.asset)
      XCTAssertEqual(asset.sha256, SHA256.hash(data: gif).map { String(format: "%02x", $0) }.joined())
      XCTAssertEqual(asset.url, "https://example.org/rock.gif?w=320")
      XCTAssertEqual(asset.mimeType, "image/gif")
      XCTAssertTrue((before - 160 ... after - 160).contains(try XCTUnwrap(asset.loopStartMs)))
      XCTAssertNil(try XCTUnwrap(images.first { $0.frame.y == 300 }).asset)
    }

    @MainActor
    func testTheLoopStartHoldsWhileTheAnimationRunsOnAndMovesWhenItRestarts() throws {
      let view = animated(frame: 2)
      let image = try XCTUnwrap(view.image)

      let first = ReplayAnimatedImage.source(of: view, image: image, nowMs: 10_000)?.loopStartMs
      view.currentFrameIndex = 5
      let running = ReplayAnimatedImage.source(of: view, image: image, nowMs: 10_250)?.loopStartMs
      view.currentFrameIndex = 0
      let restarted = ReplayAnimatedImage.source(of: view, image: image, nowMs: 10_300)?.loopStartMs

      XCTAssertEqual(first, 9840)
      XCTAssertEqual(running, 9840)
      XCTAssertEqual(restarted, 10_300)
    }

    func testOnlyHttpUrlsWithoutCredentialsAreSent() {
      let cases: [(String, String?)] = [
        ("https://upload.example.org/a.gif?width=320", "https://upload.example.org/a.gif?width=320"),
        ("http://example.org/a.gif", "http://example.org/a.gif"),
        ("file:///var/mobile/a.gif", nil),
        ("data:image/gif;base64,R0lGOD", nil),
        ("https://user:pass@example.org/a.gif", nil),
        ("https://example.org/a.gif?token=abc", nil),
        ("https://example.org/a.gif?Signature=abc", nil),
        ("https://bucket.s3.amazonaws.com/a.gif?X-Amz-Credential=abc", nil),
        ("https://storage.googleapis.com/a.gif?x-goog-signature=abc", nil),
      ]

      for (url, expected) in cases {
        XCTAssertEqual(ReplayAnimatedImage.sanitized(URL(string: url)!), expected, url)
      }
    }
  }
#endif
