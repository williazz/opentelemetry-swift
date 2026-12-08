/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @testable import SessionReplay
  import UIKit
  import XCTest

  private final class MetalView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
  }

  @MainActor
  final class ReplayEmbeddedContentTests: XCTestCase {
    private var window: UIWindow!
    private var host: MetalView!
    private var source: UIKitCaptureSource!

    override func setUp() async throws {
      await MainActor.run {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.isHidden = false
        host = MetalView(frame: CGRect(x: 10, y: 100, width: 300, height: 400))
        window.addSubview(host)
        source = UIKitCaptureSource(config: SessionReplayConfig(), touches: { _ in }, clicks: { _ in })
      }
    }

    private func capture() -> ReplayCapture {
      source.capture(windows: [window], bounds: window.bounds, scale: 3)
    }

    private func replayed(_ capture: ReplayCapture, privacy: ReplayPrivacy = ReplayPrivacy()) -> [Wireframe] {
      ReplayFrameBuilder.frame(timestamp: Date(), viewport: capture.viewport, screen: capture.screen, captured: capture.wireframes,
                               privacy: privacy, maximumWireframes: 1500).wireframes
    }

    private func content() -> ReplayEmbeddedContent {
      let content = ReplayEmbeddedContent()
      content.update([
        CapturedWireframe(Wireframe(id: 4, kind: .shape, frame: ReplayRect(x: 0, y: 0, width: 300, height: 400),
                                    background: ReplayColor(red: 16, green: 32, blue: 48))),
        CapturedWireframe(Wireframe(id: 9, kind: .text, frame: ReplayRect(x: 20, y: 380, width: 200, height: 40),
                                    clip: ReplayRect(x: 0, y: 0, width: 300, height: 400), opacity: 0.5,
                                    text: ReplayText(value: "Petra", color: nil, fontSize: 17)),
                          textRole: .display),
      ], screen: "/details", mainThreadMicros: 1200)
      return content
    }

    func testFallsBackToThePlaceholderUntilContentArrives() {
      let content = ReplayEmbeddedContent()
      host.sessionReplayContent = content

      let wireframes = replayed(capture())

      XCTAssertEqual(wireframes.map(\.label), ["metal"])
      XCTAssertTrue(content.wasWalked(within: 1))
    }

    func testDrawsContentInWindowPointsInsideTheWalkClip() {
      host.removeFromSuperview()
      host = MetalView(frame: CGRect(x: 10, y: 100, width: 300, height: 400))
      host.alpha = 0.5
      window.addSubview(host)
      host.sessionReplayContent = content()

      let wireframes = replayed(capture(), privacy: ReplayPrivacy(text: .none))

      XCTAssertEqual(wireframes.count, 2)
      XCTAssertFalse(wireframes.contains { $0.label == "metal" })
      XCTAssertEqual(wireframes[0].frame, ReplayRect(x: 10, y: 100, width: 300, height: 400))
      XCTAssertEqual(wireframes[0].opacity, 0.5)
      XCTAssertEqual(wireframes[1].frame, ReplayRect(x: 30, y: 480, width: 200, height: 40))
      XCTAssertEqual(wireframes[1].clip, ReplayRect(x: 10, y: 100, width: 300, height: 400))
      XCTAssertEqual(wireframes[1].opacity, 0.25)
      XCTAssertEqual(wireframes[1].text?.value, "Petra")
    }

    func testKeepsIdentifiersStableAndClearOfViewsAndSwiftUIRuns() {
      host.sessionReplayContent = content()

      let first = replayed(capture()).map(\.id)
      let second = replayed(capture()).map(\.id)

      XCTAssertEqual(first, second)
      for id in first {
        XCTAssertEqual(id >> 51, 1, "\(id)")
        XCTAssertLessThan(id, 1 << 52)
      }
      XCTAssertEqual(Set(first.map { $0 & 0xFFFF_FFFF }), [4, 9])
    }

    func testMasksEmbeddedTextAsViewsAreMasked() {
      host.sessionReplayContent = content()

      let text = replayed(capture()).compactMap(\.text).first

      XCTAssertNil(text?.value)
      XCTAssertEqual(text?.maskedLength, 5)
    }

    func testHiddenHostDrawsOnePlaceholderAndNeverReadsContent() {
      let content = content()
      host.sessionReplayContent = content
      host.sessionReplayPrivacy = .hide

      let wireframes = replayed(capture(), privacy: ReplayPrivacy(text: .none))

      XCTAssertEqual(wireframes.map(\.label), ["hidden"])
      XCTAssertFalse(content.wasWalked(within: 60))
    }

    func testAncestorMaskOverridesEmbeddedText() {
      let parent = UIView(frame: window.bounds)
      window.addSubview(parent)
      parent.addSubview(host)
      parent.sessionReplayPrivacy = .mask
      host.sessionReplayContent = content()

      let text = replayed(capture(), privacy: ReplayPrivacy(text: .none)).compactMap(\.text).first

      XCTAssertNil(text?.value)
    }

    func testAncestorMaskWinsOverAnEmbeddedUnmask() {
      let parent = UIView(frame: window.bounds)
      window.addSubview(parent)
      parent.addSubview(host)
      parent.sessionReplayPrivacy = .mask
      let content = ReplayEmbeddedContent()
      content.update([CapturedWireframe(Wireframe(id: 9, kind: .text, frame: ReplayRect(x: 0, y: 0, width: 200, height: 40),
                                                  text: ReplayText(value: "Petra", color: nil, fontSize: 17)),
                                        textRole: .display, privacyOverride: .unmask)])
      host.sessionReplayContent = content

      let text = replayed(capture()).compactMap(\.text).first

      XCTAssertNil(text?.value)
      XCTAssertEqual(text?.maskedLength, 5)
    }

    func testEmbeddedMaskTightensAnUnmaskedHost() {
      host.sessionReplayPrivacy = .unmask
      let content = ReplayEmbeddedContent()
      content.update([CapturedWireframe(Wireframe(id: 9, kind: .text, frame: ReplayRect(x: 0, y: 0, width: 200, height: 40),
                                                  text: ReplayText(value: "Petra", color: nil, fontSize: 17)),
                                        textRole: .display, privacyOverride: .mask)])
      host.sessionReplayContent = content

      let text = replayed(capture(), privacy: ReplayPrivacy(text: .none)).compactMap(\.text).first

      XCTAssertNil(text?.value)
    }

    func testDropsEmbeddedWireframesTooLargeOrTooSmallToDraw() {
      let content = ReplayEmbeddedContent()
      content.update([
        CapturedWireframe(Wireframe(id: 1, kind: .shape, frame: ReplayRect(x: -.infinity, y: -.infinity, width: .infinity, height: .infinity))),
        CapturedWireframe(Wireframe(id: 2, kind: .shape, frame: ReplayRect(x: 0, y: 0, width: 2e7, height: 10))),
        CapturedWireframe(Wireframe(id: 3, kind: .shape, frame: ReplayRect(x: 0, y: 0, width: 0, height: 10))),
        CapturedWireframe(Wireframe(id: 4, kind: .shape, frame: ReplayRect(x: 0, y: 0, width: 10, height: 10))),
      ])
      host.sessionReplayContent = content

      let ids = replayed(capture()).map { $0.id & 0xFFFF_FFFF }

      XCTAssertEqual(ids, [4])
    }

    func testKeepsTwoHostsInOneWindowApart() {
      let second = MetalView(frame: CGRect(x: 10, y: 520, width: 300, height: 200))
      window.addSubview(second)
      host.sessionReplayContent = content()
      let secondContent = ReplayEmbeddedContent()
      secondContent.update([CapturedWireframe(Wireframe(id: 4, kind: .shape, frame: ReplayRect(x: 0, y: 0, width: 300, height: 200),
                                                        background: ReplayColor(red: 48, green: 32, blue: 16)))])
      second.sessionReplayContent = secondContent

      let ids = replayed(capture()).map(\.id)

      XCTAssertEqual(ids.count, 3)
      XCTAssertEqual(Set(ids).count, 3)
      XCTAssertEqual(ids.filter { $0 & 0xFFFF_FFFF == 4 }.count, 2)
    }

    func testCountsTheRenderersTimeOnceAndBringsTheNextWalkForward() {
      let content = content()
      host.sessionReplayContent = content
      var changes = 0
      source.onChange = { changes += 1 }

      XCTAssertEqual(capture().additionalMainThreadMicros, 1200)
      XCTAssertEqual(capture().additionalMainThreadMicros, 0)
      content.update(content.wireframes, mainThreadMicros: 300)

      XCTAssertEqual(changes, 1)
      XCTAssertEqual(capture().additionalMainThreadMicros, 300)
    }

    func testSendsEmbeddedImagesAsResourcesOnlyWhenImagesAreContent() {
      let image = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
      }
      let content = ReplayEmbeddedContent()
      content.update([CapturedWireframe(Wireframe(id: 2, kind: .image, frame: ReplayRect(x: 0, y: 0, width: 50, height: 50)))],
                     images: [0: image])
      host.sessionReplayContent = content

      var placeholder = capture()
      XCTAssertFalse(content.capturesImages)
      XCTAssertTrue((placeholder.finish?(&placeholder.wireframes) ?? []).isEmpty)

      source = UIKitCaptureSource(config: SessionReplayConfig(privacy: ReplayPrivacy(images: .content)), touches: { _ in }, clicks: { _ in })
      var captured = capture()
      let resources = captured.finish?(&captured.wireframes) ?? []

      XCTAssertTrue(content.capturesImages)
      XCTAssertEqual(resources.count, 1)
      XCTAssertNotNil(resources.first?.id)
      XCTAssertEqual(captured.wireframes.first { $0.wireframe.kind == .image }?.wireframe.imageId, resources.first?.id)
    }

    func testUsesTheContentScreenNameWhenTheHostIsTheTopController() {
      let controller = UIViewController()
      controller.view = host
      window.rootViewController = controller
      host.sessionReplayContent = content()

      XCTAssertEqual(capture().screen, "/details")
    }
  }
#endif
