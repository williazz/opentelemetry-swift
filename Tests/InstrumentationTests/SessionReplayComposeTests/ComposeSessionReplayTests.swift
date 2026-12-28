/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  @testable import SessionReplayCompose
  import UIKit
  import XCTest

  private final class MetalView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
  }

  @objc(CMPMetalLayer) private final class SurfaceLayer: CALayer {}

  private final class SurfaceView: UIView {
    override class var layerClass: AnyClass { SurfaceLayer.self }
  }

  /// The sample message the Kotlin library's ReplayCodecTest encodes, byte for byte.
  private let sampleHex = "01d2040000050000002f686f6d650300000007000000000200000000803f00000040000040400000804044332211000000000000803fffffffff011d030300000000000000000000c8420000a0410000000000000000000048420000a041ddccbbaa00000040000000000000003f0600000050c3a974726100008841010403020101020103000202000000c3a9090000000220000000000000000000000000204100002041000000000000803f2a000000"

  private func bytes(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
      let next = hex.index(index, offsetBy: 2)
      data.append(UInt8(hex[index ..< next], radix: 16)!)
      index = next
    }
    return data
  }

  @MainActor
  final class ComposeSessionReplayTests: XCTestCase {
    func testDecodesTheKotlinSampleMessage() throws {
      let capture = try FlutterReplayDecoder.decode(bytes(sampleHex))

      XCTAssertEqual(capture.walkMicros, 1234)
      XCTAssertEqual(capture.screen, "/home")
      XCTAssertEqual(capture.wireframes.count, 3)
      let shape = capture.wireframes[0].wireframe
      XCTAssertEqual(shape.kind, .shape)
      XCTAssertEqual(shape.frame, ReplayRect(x: 1, y: 2, width: 3, height: 4))
      XCTAssertEqual(shape.background, ReplayColor(red: 0x11, green: 0x22, blue: 0x33, alpha: 0x44))
      let text = capture.wireframes[1]
      XCTAssertEqual(text.textRole, .secure)
      XCTAssertEqual(text.privacyOverride, .hide)
      XCTAssertEqual(text.wireframe.text?.value, "Pétra")
      XCTAssertEqual(text.wireframe.text?.fontSize, 17)
      XCTAssertEqual(text.wireframe.text?.alignment, .right)
      XCTAssertEqual(text.wireframe.text?.maximumLines, 3)
      XCTAssertEqual(text.wireframe.label, "é")
      XCTAssertEqual(text.wireframe.clip, ReplayRect(x: 0, y: 0, width: 50, height: 20))
      XCTAssertEqual(capture.imageRefs, [2: 42])
    }

    func testFindsComposeRenderingViewByLayer() {
      let container = UIView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
      let surface = SurfaceView(frame: container.bounds)
      container.addSubview(UIView())
      container.addSubview(surface)

      XCTAssertTrue(ComposeSessionReplay.renderingView(in: container) === surface)

      let legacy = UIView(frame: container.bounds)
      let metal = MetalView(frame: container.bounds)
      legacy.addSubview(metal)
      XCTAssertTrue(ComposeSessionReplay.renderingView(in: legacy) === metal)
    }

    func testFrameNotificationSuppliesContentToTheRenderingViewAndReplies() throws {
      ComposeSessionReplay.install()
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      let container = UIView(frame: window.bounds)
      let surface = SurfaceView(frame: CGRect(x: 0, y: 100, width: 390, height: 744))
      container.addSubview(surface)
      window.addSubview(container)
      let reply = NSMutableDictionary()

      NotificationCenter.default.post(name: ComposeSessionReplay.frameNotification, object: container,
                                      userInfo: ["data": bytes(sampleHex), "reply": reply])

      XCTAssertEqual((reply["status"] as? NSNumber)?.intValue, 1)
      let content = try XCTUnwrap(surface.sessionReplayContent)
      XCTAssertEqual(content.wireframes.count, 3)
      let source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })
      let walked = source.capture(windows: [window], bounds: window.bounds, scale: 3).wireframes.map(\.wireframe)
      XCTAssertTrue(walked.contains { $0.kind == .shape && $0.frame == ReplayRect(x: 1, y: 102, width: 3, height: 4) })
      XCTAssertFalse(walked.contains { $0.kind == .placeholder && $0.label == "metal" })
    }

    func testRejectsMalformedFrames() {
      let container = UIView()
      container.addSubview(SurfaceView())

      XCTAssertEqual(ComposeSessionReplay.receive(Data([2, 0, 0]), in: container), 0)
      XCTAssertEqual(ComposeSessionReplay.receive(bytes(sampleHex), in: nil), 0)
    }

    func testKeepsImagesTheKotlinSidePosts() {
      ComposeSessionReplay.install()
      let image = Data([5, 0, 0, 0, 1, 0, 1, 0, 255, 0, 255, 255])

      NotificationCenter.default.post(name: ComposeSessionReplay.imageNotification, object: nil, userInfo: ["data": image])

      XCTAssertNotNil(ComposeSessionReplay.image(5))
    }
  }
#endif
