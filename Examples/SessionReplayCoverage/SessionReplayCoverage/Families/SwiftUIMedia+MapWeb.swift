/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AVKit
import MapKit
import SwiftUI
import WebKit

extension SwiftUIMediaFamily {
  @MainActor static var mapWebScreens: [CoverageScreen] {
    [
      CoverageScreen(id: "swiftui.media.map",
                     components: ["Map", "mapStyle", "mapControls", "mapControlVisibility", "mapScope", "mapCameraKeyframeAnimator", "Marker",
                                  "Annotation", "MapPolyline", "MapCircle", "MapPolygon", "MapCompass", "MapScaleView", "MapPitchToggle"],
                     states: [
                       SB.state("standard", 0, hold: 5),
                       SB.state("imagery", 1, hold: 5),
                       SB.state("hybrid-realistic", 2, hold: 5),
                       SB.state("camera-keyframes", 3, hold: 5),
                       SB.state("muted-standard", 4, hold: 5),
                     ]) {
        stepped { SBMapScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.media.map-item-detail", components: ["mapItemDetailSheet", "mapItemDetailPopover"],
                     states: [
                       SB.state("map", 0, hold: 4),
                       SB.state("detail-sheet", 1, hold: 5, present: true, after: 1.1, presented: "mapItemDetailSheet#sheet"),
                       SB.state("detail-popover", 2, hold: 5, present: true, after: 1.1, presented: "mapItemDetailPopover#popover"),
                     ]) {
        stepped { SBMapDetailScreen(step: $0) }
      },
      CoverageScreen(id: "swiftui.media.video-player", components: ["VideoPlayer"], hold: 5) {
        hosting(SBVideoScreen())
      },
      CoverageScreen(id: "swiftui.media.web-view", components: ["WebView", "webViewContentBackground", "webViewScrollPosition"],
                     states: [SB.state("top", 0, hold: 4.5), SB.state("scrolled", 1, hold: 4)]) {
        stepped { SBWebScreen(step: $0) }
      },
    ]
  }
}

private enum SBPlaces {
  static let ferry = CLLocationCoordinate2D(latitude: 37.7955, longitude: -122.3937)
  static let tower = CLLocationCoordinate2D(latitude: 37.8024, longitude: -122.4058)
  static let pier = CLLocationCoordinate2D(latitude: 37.8087, longitude: -122.4098)
  static let park = CLLocationCoordinate2D(latitude: 37.7880, longitude: -122.4075)
  static let region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.7985, longitude: -122.4020),
                                         span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03))
}

private struct SBMapScreen: View {
  @ObservedObject var step: SBStep
  @Namespace private var scope

  private var style: MapStyle {
    switch step.value {
    case 1: .imagery(elevation: .flat)
    case 2: .hybrid(elevation: .realistic, pointsOfInterest: .including([.cafe, .park]), showsTraffic: false)
    case 4: .standard(emphasis: .muted, pointsOfInterest: .excludingAll)
    default: .standard(elevation: .flat, pointsOfInterest: .all)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("Map").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
      Map(initialPosition: .region(SBPlaces.region), scope: scope) {
        Marker("Ferry Building", systemImage: "ferry.fill", coordinate: SBPlaces.ferry).tint(.blue)
        Marker("Coit Tower", coordinate: SBPlaces.tower)
        Annotation("Pier 39", coordinate: SBPlaces.pier) {
          Image(systemName: "fish.fill").padding(6).foregroundStyle(.white).background(.orange, in: .circle)
        }
        MapPolyline(coordinates: [SBPlaces.ferry, SBPlaces.tower, SBPlaces.pier]).stroke(.purple, lineWidth: 5)
        MapCircle(center: SBPlaces.park, radius: 250).foregroundStyle(.green.opacity(0.35)).stroke(.green, lineWidth: 2)
        MapPolygon(coordinates: [CLLocationCoordinate2D(latitude: 37.792, longitude: -122.400), CLLocationCoordinate2D(latitude: 37.794, longitude: -122.396),
                                 CLLocationCoordinate2D(latitude: 37.790, longitude: -122.395)])
          .foregroundStyle(.red.opacity(0.4))
      }
      .mapStyle(style)
      .mapControls {
        MapCompass()
        MapPitchToggle()
        MapScaleView()
      }
      .mapControlVisibility(.visible)
      .mapCameraKeyframeAnimator(trigger: step.value == 3) { camera in
        KeyframeTrack(\MapCamera.heading) {
          CubicKeyframe(camera.heading + 60, duration: 2.5)
        }
        KeyframeTrack(\MapCamera.pitch) {
          CubicKeyframe(55, duration: 2.5)
        }
        KeyframeTrack(\MapCamera.distance) {
          CubicKeyframe(camera.distance * 0.6, duration: 2.5)
        }
      }
      .frame(height: 560)
      .clipShape(.rect(cornerRadius: 16))
      .coverage("Map#annotated")
      .coverage("mapStyle#current")
      .coverage("mapControls#compass-pitch-scale")
      .coverage("mapControlVisibility#visible")
      .coverage("mapCameraKeyframeAnimator#heading-pitch")
      .coverage("Marker#in-map")
      .coverage("Annotation#in-map")
      .coverage("MapPolyline#in-map")
      .coverage("MapCircle#in-map")
      .coverage("MapPolygon#in-map")
      HStack(spacing: 16) {
        MapCompass(scope: scope)
        MapScaleView(scope: scope)
        MapPitchToggle(scope: scope)
        Spacer()
      }
      .coverage("mapScope#external-controls")
      .coverage("MapCompass#external")
      .coverage("MapScaleView#external")
      .coverage("MapPitchToggle#external")
      Spacer()
    }
    .mapScope(scope)
    .padding(.horizontal, 28)
    .padding(.top, 8)
  }
}

private struct SBMapDetailScreen: View {
  @ObservedObject var step: SBStep

  private var item: MKMapItem {
    let item = MKMapItem(location: CLLocation(latitude: SBPlaces.ferry.latitude, longitude: SBPlaces.ferry.longitude), address: nil)
    item.name = "Ferry Building"
    return item
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("mapItemDetail").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
      Map(initialPosition: .region(SBPlaces.region)) {
        Marker("Ferry Building", coordinate: SBPlaces.ferry)
      }
      .frame(height: 360)
      .clipShape(.rect(cornerRadius: 16))
      .mapItemDetailSheet(isPresented: step.binding(1), item: item, displaysMap: false)
      .coverage("Map#detail-base")
      Button("Details", systemImage: "info.circle") {}
        .buttonStyle(.bordered)
        .mapItemDetailPopover(isPresented: step.binding(2), item: item, displaysMap: false)
      Spacer()
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
  }
}

private struct SBVideoScreen: View {
  @State private var player = AVPlayer(url: SBResource.videoURL)
  @State private var overlayPlayer = AVPlayer(url: SBResource.videoURL)

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("VideoPlayer").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
      VideoPlayer(player: player)
        .frame(height: 240)
        .coverage("VideoPlayer#playing")
      VideoPlayer(player: overlayPlayer) {
        VStack {
          Spacer()
          Text("Overlay caption").font(.headline).foregroundStyle(.white).padding(8).background(.black.opacity(0.5), in: .capsule).padding()
        }
      }
      .frame(height: 240)
      .coverage("VideoPlayer#overlay-paused")
      Spacer()
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
    .onAppear {
      player.isMuted = true
      player.play()
      overlayPlayer.seek(to: CMTime(seconds: 1, preferredTimescale: 600))
    }
    .onDisappear { player.pause() }
  }
}

private enum SBWebContent {
  static let url: URL = {
    let rows = (1 ... 30).map { "<p class=\"row\">Paragraph \($0): session replay shows web content as an opaque placeholder.</p>" }.joined()
    let html = """
    <html><head><meta name="viewport" content="width=device-width, initial-scale=1">
    <style>body{font-family:-apple-system;margin:16px;background:transparent}h1{color:#0072B2}.row{padding:8px;border-radius:8px;background:rgba(230,159,0,.2)}</style>
    </head><body><h1>Local HTML</h1><button>Button</button><input placeholder="Input"> \(rows)</body></html>
    """
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("coverage-web.html")
    try? html.write(to: file, atomically: true, encoding: .utf8)
    return file
  }()
}

private struct SBWebScreen: View {
  @ObservedObject var step: SBStep
  @State private var position = ScrollPosition(edge: .top)

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("WebView").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
      WebView(url: SBWebContent.url)
        .webViewScrollPosition($position)
        .frame(height: 380)
        .border(.gray.opacity(0.4))
        .coverage("WebView#local-html")
        .coverage("webViewScrollPosition#binding")
      Text("webViewContentBackground(.hidden)").font(.caption).foregroundStyle(.secondary)
      WebView(url: SBWebContent.url)
        .webViewContentBackground(.hidden)
        .frame(height: 300)
        .background(LinearGradient(colors: [.orange, .pink], startPoint: .top, endPoint: .bottom))
        .coverage("webViewContentBackground#hidden")
      Spacer()
    }
    .padding(.horizontal, 28)
    .padding(.top, 8)
    .onChange(of: step.value) { _, value in
      withAnimation { if value == 1 { position.scrollTo(y: 600) } else { position.scrollTo(edge: .top) } }
    }
  }
}
