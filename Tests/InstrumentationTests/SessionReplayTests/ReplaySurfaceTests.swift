/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import SessionReplay
import XCTest

final class ReplaySurfaceWireTests: XCTestCase {
  private let paris = ReplayMap(mapType: .hybrid, isDark: true,
                                camera: ReplayMapCamera(latitude: 48.858372, longitude: 2.294481, latitudeSpan: 0.0312,
                                                        longitudeSpan: 0.025, heading: 30, pitch: 45))
  private let clip = ReplayVideo(state: .playing, time: 7250, anchor: 1_700_000_000_500, duration: 60000, rate: 1,
                                 videoRect: ReplayRect(x: 0, y: 120, width: 390, height: 219), url: "https://cdn.example.com/a.m3u8")

  func testAMapCameraAndVideoPlaybackTravelUnderTheirAgreedNames() {
    let wireframes = [
      Wireframe(id: 1, kind: .placeholder, frame: ReplayRect(x: 0, y: 0, width: 390, height: 600), label: "map", map: paris),
      Wireframe(id: 2, kind: .placeholder, frame: ReplayRect(x: 0, y: 100, width: 390, height: 300),
                background: ReplayColor(red: 0, green: 0, blue: 0), label: "video", video: clip),
    ]

    let json = ReplayEncoder.snapshot(frame(wireframes), stats: ReplayCaptureStats())

    XCTAssertEqual(json, """
    {"v":1,"ts":1700000000000,"vp":[390,844,3],"scr":"Home","wf":[\
    {"id":1,"k":"p","f":[0,0,390,600],"lb":"map","mp":{"c":[48.858372,2.294481],"span":[0.0312,0.025],"hd":30,"pt":45,"ty":"hybrid","dk":1}},\
    {"id":2,"k":"p","f":[0,100,390,300],"bg":"000000","lb":"video","vd":{"st":"play","t":7250,"at":1700000000500,"d":60000,"r":1,\
    "vr":[0,120,390,219],"u":"https://cdn.example.com/a.m3u8"}}],"st":[0,0,0]}
    """)
  }

  func testAMutationSendsAMovedCameraAndNullWhenPlaybackIsDropped() {
    let old = [Wireframe(id: 1, kind: .placeholder, frame: ReplayRect(x: 0, y: 0, width: 390, height: 600), label: "map", map: paris),
               Wireframe(id: 2, kind: .placeholder, frame: ReplayRect(x: 0, y: 600, width: 390, height: 200), label: "video", video: clip)]
    var new = old
    new[0].map?.camera?.latitude = 48.86
    new[1].video = nil

    let mutation = WireframeDiff.mutation(from: old, to: new)
    let json = ReplayEncoder.mutation(mutation, timestamp: Date(timeIntervalSince1970: 1_700_000_000), screen: nil, viewport: nil,
                                      touches: [], stats: ReplayCaptureStats())

    XCTAssertEqual(WireframeDiff.apply(mutation, to: old), new)
    XCTAssertTrue(json.contains(#"{"id":1,"mp":{"c":[48.86,2.294481],"#), json)
    XCTAssertTrue(json.contains(#"{"id":2,"vd":null}"#), json)
  }

  func testMaskedTextDropsTheCameraAndPlayback() {
    let map = Wireframe(id: 1, kind: .placeholder, frame: ReplayRect(x: 0, y: 0, width: 390, height: 600), label: "map", map: paris)
    let video = Wireframe(id: 2, kind: .placeholder, frame: ReplayRect(x: 0, y: 0, width: 390, height: 200), label: "video", video: clip)
    let cases: [(ReplayPrivacy.TextMasking, ReplayPrivacyOverride?, Bool)] = [
      (.all, nil, false), (.inputs, nil, true), (.none, nil, true), (.none, .mask, false), (.none, .hide, false), (.all, .unmask, true),
    ]
    for (text, override, kept) in cases {
      var maskedMap = map, maskedVideo = video
      ReplayFrameBuilder.mask(&maskedMap, role: .none, override: override, privacy: ReplayPrivacy(text: text, maps: .camera, video: .source))
      ReplayFrameBuilder.mask(&maskedVideo, role: .none, override: override, privacy: ReplayPrivacy(text: text, maps: .camera, video: .source))
      XCTAssertEqual(maskedMap.map != nil, kept, "\(text) \(String(describing: override))")
      XCTAssertEqual(maskedVideo.video != nil, kept, "\(text) \(String(describing: override))")
      XCTAssertEqual(maskedMap.label, "map")
    }
  }
}

#if os(iOS)
  import AVFoundation
  import MetalKit
  import SceneKit
  import SpriteKit
  import UIKit

  final class ReplaySurfaceCaptureTests: XCTestCase {
    @MainActor
    private func capture(_ build: (UIWindow) -> Void, privacy: ReplayPrivacy) -> [Wireframe] {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      defer { window.isHidden = true }
      build(window)
      window.layoutIfNeeded()
      let source = UIKitCaptureSource(config: SessionReplayConfig(privacy: privacy), touches: { _ in }, clicks: { _ in })
      let capture = source.capture(windows: [window], bounds: window.bounds, scale: 3)
      return ReplayFrameBuilder.frame(timestamp: Date(), viewport: capture.viewport, screen: nil, captured: capture.wireframes,
                                      privacy: privacy, maximumWireframes: 1500).wireframes
    }

    @MainActor
    func testAMetalLayerIsALabelledPlaceholderWithItsBackgroundAndNothingInside() {
      let wireframes = capture({ window in
        let host = UIView(frame: CGRect(x: 0, y: 100, width: 390, height: 400))
        host.backgroundColor = .black
        let metal = CAMetalLayer()
        metal.frame = host.bounds
        let inside = CALayer()
        inside.frame = CGRect(x: 10, y: 10, width: 50, height: 50)
        inside.backgroundColor = UIColor.red.cgColor
        metal.addSublayer(inside)
        host.layer.addSublayer(metal)
        window.addSubview(host)
      }, privacy: ReplayPrivacy(text: .none))

      let placeholder = wireframes.first { $0.label == "metal" }
      XCTAssertEqual(placeholder?.kind, .placeholder)
      XCTAssertEqual(placeholder?.frame, ReplayRect(x: 0, y: 100, width: 390, height: 400))
      XCTAssertEqual(placeholder?.background, ReplayColor(red: 0, green: 0, blue: 0))
      XCTAssertFalse(wireframes.contains { $0.frame == ReplayRect(x: 10, y: 110, width: 50, height: 50) })
    }

    @MainActor
    func testASpriteKitPlaceholderTakesItsScenesBackground() {
      let wireframes = capture({ window in
        let sprite = SKView(frame: CGRect(x: 0, y: 100, width: 390, height: 400))
        sprite.backgroundColor = .black
        let scene = SKScene(size: sprite.bounds.size)
        scene.backgroundColor = UIColor(red: 0, green: 0.5, blue: 1, alpha: 1)
        sprite.presentScene(scene)
        window.addSubview(sprite)
      }, privacy: ReplayPrivacy(text: .none))

      XCTAssertEqual(wireframes.first { $0.label == "sprite" }?.background, ReplayColor(red: 0, green: 128, blue: 255))
    }

    @MainActor
    func testASceneKitPlaceholderTakesItsScenesColourBackgroundOverItsViews() {
      let wireframes = capture({ window in
        let sceneView = SCNView(frame: CGRect(x: 0, y: 100, width: 390, height: 400))
        sceneView.backgroundColor = .darkGray
        let scene = SCNScene()
        scene.background.contents = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
        sceneView.scene = scene
        window.addSubview(sceneView)
      }, privacy: ReplayPrivacy(text: .none))

      XCTAssertEqual(wireframes.first { $0.label == "scene" }?.background, ReplayColor(red: 255, green: 0, blue: 0))
    }

    @MainActor
    func testAMetalViewPlaceholderTakesASetClearColourAndOtherwiseItsViewsBackground() throws {
      let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
      let wireframes = capture({ window in
        let cleared = MTKView(frame: CGRect(x: 0, y: 100, width: 390, height: 300), device: device)
        cleared.clearColor = MTLClearColor(red: 1, green: 1, blue: 0, alpha: 1)
        cleared.isPaused = true
        let unset = MTKView(frame: CGRect(x: 0, y: 450, width: 390, height: 300), device: device)
        unset.backgroundColor = .white
        unset.isPaused = true
        window.addSubview(cleared)
        window.addSubview(unset)
      }, privacy: ReplayPrivacy(text: .none))

      let metal = wireframes.filter { $0.label == "metal" }.sorted { $0.frame.y < $1.frame.y }
      XCTAssertEqual(metal.map(\.background), [ReplayColor(red: 255, green: 255, blue: 0), ReplayColor(red: 255, green: 255, blue: 255)])
    }

    @MainActor
    func testAMetalLayerWithNoColourAnywhereIsANeutralGreyPlaceholder() {
      let wireframes = capture({ window in
        let host = UIView(frame: window.bounds)
        let metal = CAMetalLayer()
        metal.frame = host.bounds
        host.layer.addSublayer(metal)
        window.addSubview(host)
      }, privacy: ReplayPrivacy(text: .none))

      XCTAssertEqual(wireframes.first { $0.label == "metal" }?.background, ReplayColor(red: 230, green: 230, blue: 230))
    }

    @MainActor
    func testAPausedPlayerLayerSendsItsStateButNotItsFileAddress() {
      let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("missing.mp4")
      let wireframes = capture({ window in
        let host = UIView(frame: CGRect(x: 0, y: 100, width: 390, height: 220))
        let layer = AVPlayerLayer(player: AVPlayer(url: url))
        layer.frame = host.bounds
        host.layer.addSublayer(layer)
        window.addSubview(host)
      }, privacy: ReplayPrivacy(text: .none, video: .source))

      let video = wireframes.first { $0.label == "video" }
      XCTAssertEqual(video?.kind, .placeholder)
      XCTAssertEqual(video?.video?.state, .paused)
      XCTAssertEqual(video?.video?.rate, 0)
      XCTAssertNil(video?.video?.url)
    }

    @MainActor
    func testOnlyTheSchemeHostAndPathOfAWebAddressAreSent() {
      XCTAssertEqual(ReplaySurfaces.publicAddress(URL(string: "https://user:pw@cdn.example.com/v/a.m3u8?token=s3cret#t=4")!),
                     "https://cdn.example.com/v/a.m3u8")
      XCTAssertNil(ReplaySurfaces.publicAddress(URL(fileURLWithPath: "/var/mobile/a.mp4")))
      XCTAssertNil(ReplaySurfaces.publicAddress(URL(string: "blob:https://example.com/1")!))
    }
  }
#endif
