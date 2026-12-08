/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import SessionReplay
import XCTest

final class ReplayMapWireTests: XCTestCase {
  private let paris = ReplayMap(mapType: .hybrid, isDark: true,
                                camera: ReplayMapCamera(latitude: 48.858372, longitude: 2.294481, latitudeSpan: 0.0312,
                                                        longitudeSpan: 0.025, heading: 30, pitch: 45))

  func testAMapCameraTravelsUnderItsAgreedNames() {
    let wireframes = [Wireframe(id: 1, kind: .placeholder, frame: ReplayRect(x: 0, y: 0, width: 390, height: 600), label: "map", map: paris)]

    let json = ReplayEncoder.snapshot(frame(wireframes), stats: ReplayCaptureStats())

    XCTAssertEqual(json, """
    {"v":1,"ts":1700000000000,"vp":[390,844,3],"scr":"Home","wf":[\
    {"id":1,"k":"p","f":[0,0,390,600],"lb":"map","mp":{"c":[48.858372,2.294481],"span":[0.0312,0.025],"hd":30,"pt":45,"ty":"hybrid","dk":1}}],\
    "st":[0,0,0]}
    """)
  }

  func testAMapWithoutACameraSendsOnlyItsType() {
    let wireframes = [Wireframe(id: 1, kind: .placeholder, frame: ReplayRect(x: 0, y: 0, width: 390, height: 600), label: "map",
                                map: ReplayMap(mapType: .satellite))]

    let json = ReplayEncoder.snapshot(frame(wireframes), stats: ReplayCaptureStats())

    XCTAssertTrue(json.contains(#""lb":"map","mp":{"ty":"satellite"}}"#), json)
  }

  func testAMutationSendsAMovedCameraAndNullWhenTheMapIsDropped() {
    let old = [Wireframe(id: 1, kind: .placeholder, frame: ReplayRect(x: 0, y: 0, width: 390, height: 600), label: "map", map: paris),
               Wireframe(id: 2, kind: .placeholder, frame: ReplayRect(x: 0, y: 600, width: 390, height: 200), label: "map", map: paris)]
    var new = old
    new[0].map?.camera?.latitude = 48.86
    new[1].map = nil

    let mutation = WireframeDiff.mutation(from: old, to: new)
    let json = ReplayEncoder.mutation(mutation, timestamp: Date(timeIntervalSince1970: 1_700_000_000), screen: nil, viewport: nil,
                                      touches: [], stats: ReplayCaptureStats())

    XCTAssertEqual(WireframeDiff.apply(mutation, to: old), new)
    XCTAssertTrue(json.contains(#"{"id":1,"mp":{"c":[48.86,2.294481],"#), json)
    XCTAssertTrue(json.contains(#"{"id":2,"mp":null}"#), json)
  }

  func testMaskedTextDropsTheMap() {
    let map = Wireframe(id: 1, kind: .placeholder, frame: ReplayRect(x: 0, y: 0, width: 390, height: 600), label: "map", map: paris)
    let cases: [(ReplayPrivacy.TextMasking, ReplayPrivacyOverride?, Bool)] = [
      (.all, nil, false), (.inputs, nil, true), (.none, nil, true), (.none, .mask, false), (.none, .hide, false), (.all, .unmask, true),
    ]
    for (text, override, kept) in cases {
      var masked = map
      ReplayFrameBuilder.mask(&masked, role: .none, override: override, privacy: ReplayPrivacy(text: text, maps: .camera))
      XCTAssertEqual(masked.map != nil, kept, "\(text) \(String(describing: override))")
      XCTAssertEqual(masked.label, "map")
    }
  }
}

#if os(iOS)
  import MapKit
  import UIKit

  final class ReplayMapCaptureTests: XCTestCase {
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
    func testAMapSendsItsTypeAndItsCameraOnlyWhenOptedInWhereTextShows() {
      let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 48.8584, longitude: 2.2945),
                                      span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03))
      let build: (UIWindow) -> Void = { window in
        let map = MKMapView(frame: window.bounds)
        map.mapType = .satellite
        map.setRegion(region, animated: false)
        window.addSubview(map)
      }

      let opted = capture(build, privacy: ReplayPrivacy(text: .none, maps: .camera))
      let byDefault = capture(build, privacy: ReplayPrivacy(text: .none))
      let masked = capture(build, privacy: ReplayPrivacy(text: .all, maps: .camera))

      let map = opted.first { $0.label == "map" }
      XCTAssertEqual(map?.kind, .placeholder)
      XCTAssertEqual(map?.map?.mapType, .satellite)
      XCTAssertEqual(map?.map?.camera?.latitude ?? 0, 48.8584, accuracy: 0.01)
      XCTAssertEqual(map?.map?.camera?.longitude ?? 0, 2.2945, accuracy: 0.01)
      XCTAssertGreaterThan(map?.map?.camera?.longitudeSpan ?? 0, 0)
      XCTAssertFalse(opted.contains { $0.label == "metal" })
      let plain = byDefault.first { $0.label == "map" }
      XCTAssertEqual(plain?.map?.mapType, .satellite)
      XCTAssertNil(plain?.map?.camera)
      XCTAssertNotNil(masked.first { $0.label == "map" })
      XCTAssertNil(masked.first { $0.label == "map" }?.map)
    }

    @MainActor
    func testAnAnnotationViewDrawsOverACameraRecordedMap() {
      let wireframes = capture({ window in
        let map = MKMapView(frame: window.bounds)
        let badge = UIView(frame: CGRect(x: 100, y: 200, width: 40, height: 40))
        badge.backgroundColor = .systemRed
        map.addSubview(badge)
        window.addSubview(map)
      }, privacy: ReplayPrivacy(text: .none, maps: .camera))

      let mapIndex = wireframes.firstIndex { $0.label == "map" }
      let badgeIndex = wireframes.firstIndex { $0.frame == ReplayRect(x: 100, y: 200, width: 40, height: 40) }
      XCTAssertNotNil(mapIndex)
      XCTAssertNotNil(badgeIndex)
      if let mapIndex, let badgeIndex { XCTAssertLessThan(mapIndex, badgeIndex) }
    }
  }
#endif
