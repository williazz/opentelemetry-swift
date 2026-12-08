/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import SessionReplay
import XCTest

final class ReplaySurfaceWireTests: XCTestCase {
  private let paris = ReplayMapCamera(latitude: 48.858372, longitude: 2.294481, latitudeSpan: 0.0312, longitudeSpan: 0.025,
                                      heading: 30, pitch: 45, mapType: .hybrid, isDark: true)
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
    new[0].map?.latitude = 48.86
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

  func testASurfaceSnapshotFallsBackToItsLabelledPlaceholderWhereImagesAreNotSent() {
    let snapshot = Wireframe(id: 1, kind: .image, frame: ReplayRect(x: 0, y: 0, width: 390, height: 600), imageId: "ab12", label: "metal")
    let photo = Wireframe(id: 2, kind: .image, frame: ReplayRect(x: 0, y: 0, width: 40, height: 40), imageId: "cd34", label: "fill")

    var placeholderImages = snapshot, maskedView = snapshot, shown = snapshot, maskedPhoto = photo
    ReplayFrameBuilder.mask(&placeholderImages, role: .none, privacy: ReplayPrivacy(text: .none, images: .placeholder, surfaces: .content))
    ReplayFrameBuilder.mask(&maskedView, role: .none, override: .mask, privacy: ReplayPrivacy(text: .none, images: .content, surfaces: .content))
    ReplayFrameBuilder.mask(&shown, role: .none, privacy: ReplayPrivacy(text: .none, images: .content, surfaces: .content))
    ReplayFrameBuilder.mask(&maskedPhoto, role: .none, privacy: ReplayPrivacy(text: .none, images: .placeholder))

    XCTAssertEqual([placeholderImages.kind, maskedView.kind, shown.kind], [.placeholder, .placeholder, .image])
    XCTAssertEqual([placeholderImages.imageId, maskedView.imageId, shown.imageId], [nil, nil, "ab12"])
    XCTAssertEqual(placeholderImages.label, "metal")
    XCTAssertEqual(maskedPhoto.kind, .image)
  }

  func testSnapshotsNeedBothTheSurfaceOptInAndImageContent() {
    XCTAssertFalse(ReplayPrivacy().snapshotsSurfaces)
    XCTAssertFalse(ReplayPrivacy(images: .content).snapshotsSurfaces)
    XCTAssertFalse(ReplayPrivacy(images: .placeholder, surfaces: .blurred).snapshotsSurfaces)
    XCTAssertTrue(ReplayPrivacy(images: .content, surfaces: .blurred).snapshotsSurfaces)
  }
}

#if os(iOS)
  import AVFoundation
  import MapKit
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
    func testAMapSendsItsCameraOnlyWhenOptedInAndShownText() {
      let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 48.8584, longitude: 2.2945),
                                      span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03))
      let build: (UIWindow) -> Void = { window in
        let map = MKMapView(frame: window.bounds)
        map.setRegion(region, animated: false)
        window.addSubview(map)
      }

      let opted = capture(build, privacy: ReplayPrivacy(text: .none, maps: .camera)).first { $0.label == "map" }
      let byDefault = capture(build, privacy: ReplayPrivacy(text: .none)).first { $0.label == "map" }
      let masked = capture(build, privacy: ReplayPrivacy(text: .all, maps: .camera)).first { $0.label == "map" }

      XCTAssertEqual(opted?.kind, .placeholder)
      XCTAssertEqual(opted?.map?.latitude ?? 0, 48.8584, accuracy: 0.01)
      XCTAssertEqual(opted?.map?.longitude ?? 0, 2.2945, accuracy: 0.01)
      XCTAssertGreaterThan(opted?.map?.longitudeSpan ?? 0, 0)
      XCTAssertNotNil(byDefault)
      XCTAssertNil(byDefault?.map)
      XCTAssertNil(masked?.map)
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

    @MainActor
    func testASurfaceIsSnapshottedOnceSettledThenOnlyAfterAScreenChangeAndNeverWithinTheInterval() {
      func due(_ now: TimeInterval, since: TimeInterval = 0, screen: Int = 1, last: (time: TimeInterval, screen: Int)? = nil) -> Bool {
        UIKitCaptureSource.snapshotIsDue(now: now, onScreenSince: since, screen: screen, last: last, interval: 2)
      }
      XCTAssertFalse(due(0.5), "still settling")
      XCTAssertTrue(due(1), "settled, never snapshotted")
      XCTAssertFalse(due(30, last: (time: 1, screen: 1)), "already snapshotted on this screen")
      XCTAssertTrue(due(31, since: 30, screen: 2, last: (time: 1, screen: 1)), "settled after a screen change")
      XCTAssertFalse(due(30.5, since: 29.5, screen: 2, last: (time: 29, screen: 1)), "screen changed within the interval")
      XCTAssertFalse(due(30.2, since: 30, screen: 2, last: (time: 1, screen: 1)), "screen changed, not yet settled")
    }

    @MainActor
    func testSnapshotSizes() {
      let size = CGSize(width: 440, height: 956)
      XCTAssertEqual(ReplaySurfaces.snapshotPixels(for: size, capture: .blurred, maximumDimension: 320, screenScale: 3),
                     CGSize(width: 55, height: 120))
      XCTAssertEqual(ReplaySurfaces.snapshotPixels(for: size, capture: .content, maximumDimension: 320, screenScale: 3),
                     CGSize(width: 147, height: 320))
      XCTAssertEqual(ReplaySurfaces.snapshotPixels(for: CGSize(width: 40, height: 20), capture: .content, maximumDimension: 320,
                                                   screenScale: 3), CGSize(width: 120, height: 60))
    }
  }
#endif
