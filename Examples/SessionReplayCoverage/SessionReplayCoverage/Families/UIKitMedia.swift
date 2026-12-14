/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AVFoundation
import AVKit
import MapKit
import PhotosUI
import UIKit
import WebKit

enum UIKitMediaFamily: CoverageFamily {
  static let name = "UIKitMedia"

  @MainActor static var screens: [CoverageScreen] {
    [playerScreen, mapScreen, mapOverlayScreen, webScreen, calendarScreen, contentUnavailableScreen, photoPickerScreen]
  }
}

/// A muted player looping the sample video.
@MainActor
final class KitLoopingPlayer {
  let player = AVQueuePlayer()
  private var looper: AVPlayerLooper?

  init() {
    player.isMuted = true
    if let url = UIKitKit.videoURL { looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url)) }
  }
}

/// A view backed by an `AVPlayerLayer`.
final class KitPlayerLayerView: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
  var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
  var looping: KitLoopingPlayer?
}

final class KitMapDelegate: NSObject, MKMapViewDelegate {
  static let shared = KitMapDelegate()

  func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
    if let circle = overlay as? MKCircle {
      let renderer = MKCircleRenderer(circle: circle)
      renderer.fillColor = UIColor.systemBlue.withAlphaComponent(0.2)
      renderer.strokeColor = .systemBlue
      renderer.lineWidth = 2
      return renderer
    }
    if let line = overlay as? MKPolyline {
      let renderer = MKPolylineRenderer(polyline: line)
      renderer.strokeColor = .systemOrange
      renderer.lineWidth = 5
      return renderer
    }
    return MKOverlayRenderer(overlay: overlay)
  }

  func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
    guard !(annotation is MKUserLocation) else { return nil }
    let marker = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "marker")
    marker.markerTintColor = annotation.title == "Ferry Building" ? .systemPurple : .systemRed
    marker.glyphImage = UIImage(systemName: annotation.title == "Ferry Building" ? "ferry.fill" : "fork.knife")
    marker.titleVisibility = .visible
    return marker
  }
}

final class KitCalendarDelegate: NSObject, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate, UICalendarSelectionMultiDateDelegate {
  static let shared = KitCalendarDelegate()

  func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
    switch dateComponents.day {
    case 3: return .default()
    case 9: return .default(color: .systemOrange, size: .large)
    case 14: return .image(UIImage(systemName: "heart.fill"), color: .systemPink)
    case 22: return .customView {
      let label = UILabel(); label.text = "★"; label.textColor = .systemYellow; label.font = .systemFont(ofSize: 10); return label
    }
    default: return nil
    }
  }

  func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate dateComponents: DateComponents?) {}
  func multiDateSelection(_ selection: UICalendarSelectionMultiDate, didSelectDate dateComponents: DateComponents) {}
  func multiDateSelection(_ selection: UICalendarSelectionMultiDate, didDeselectDate dateComponents: DateComponents) {}
}

@MainActor
extension UIKitMediaFamily {
  static func playerLayerView(_ gravity: AVLayerVideoGravity, corner: CGFloat = 0) -> KitPlayerLayerView {
    let view = KitPlayerLayerView()
    let looping = KitLoopingPlayer()
    view.looping = looping
    view.playerLayer.player = looping.player
    view.playerLayer.videoGravity = gravity
    view.backgroundColor = .black
    view.layer.cornerRadius = corner
    view.clipsToBounds = corner > 0
    looping.player.play()
    return view
  }

  static var playerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.media.player", components: ["AVPlayerLayer", "AVPlayerViewController"], states: [
      CoverageState("playing", hold: 4),
      CoverageState("paused") { controller in
        controller.view.subviews.compactMap { ($0 as? KitPlayerLayerView)?.looping?.player }.forEach { $0.pause() }
        controller.children.compactMap { $0 as? AVPlayerViewController }.forEach { $0.player?.pause() }
      },
      CoverageState("fullscreen-player", hold: 5) { controller in
        let fullscreen = AVPlayerViewController()
        let looping = KitLoopingPlayer()
        fullscreen.player = looping.player
        objc_setAssociatedObject(fullscreen, "looping", looping, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        fullscreen.modalPresentationStyle = .fullScreen
        UIKitKit.present(fullscreen, from: controller, id: "AVPlayerViewController#fullscreen")
        looping.player.play()
      },
    ]) {
      KitFreeViewController("AVPlayerLayer / AVPlayerViewController", build: { controller in
        let fill = playerLayerView(.resizeAspectFill).tagged("fill").coverage("AVPlayerLayer#aspectFill")
        let fit = playerLayerView(.resizeAspect).tagged("fit").coverage("AVPlayerLayer#aspectFit")
        let rounded = playerLayerView(.resizeAspectFill, corner: 20).tagged("rounded").coverage("AVPlayerLayer#rounded")
        [fill, fit, rounded].forEach(controller.view.addSubview)
        let inline = AVPlayerViewController()
        let looping = KitLoopingPlayer()
        inline.player = looping.player
        objc_setAssociatedObject(inline, "looping", looping, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        controller.addChild(inline)
        controller.view.addSubview(inline.view)
        inline.view.accessibilityIdentifier = "inline"
        inline.didMove(toParent: controller)
        inline.view.coverage("AVPlayerViewController#inline")
        looping.player.play()
      }, place: { controller, content in
        let half = (content.width - 16) / 2
        controller.sampleView("fill")?.frame = CGRect(x: content.minX, y: content.minY, width: half, height: 150)
        controller.sampleView("fit")?.frame = CGRect(x: content.minX + half + 16, y: content.minY, width: half, height: 150)
        controller.sampleView("rounded")?.frame = CGRect(x: content.minX, y: content.minY + 170, width: content.width, height: 170)
        controller.sampleView("inline")?.frame = CGRect(x: content.minX, y: content.minY + 360, width: content.width, height: 260)
      })
    }
  }

  static let sanFrancisco = CLLocationCoordinate2D(latitude: 37.7955, longitude: -122.3937)

  static func map(_ configuration: MKMapConfiguration, span: Double = 0.02, pins: Bool = false) -> MKMapView {
    let map = MKMapView()
    map.preferredConfiguration = configuration
    map.region = MKCoordinateRegion(center: sanFrancisco, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span))
    map.delegate = KitMapDelegate.shared
    if pins {
      let ferry = MKPointAnnotation(); ferry.coordinate = sanFrancisco; ferry.title = "Ferry Building"
      let lunch = MKPointAnnotation(); lunch.coordinate = CLLocationCoordinate2D(latitude: 37.7925, longitude: -122.3990); lunch.title = "Lunch"
      map.addAnnotations([ferry, lunch])
    }
    return map
  }

  static var mapScreen: CoverageScreen {
    CoverageScreen(id: "uikit.media.map", components: ["MKMapView"]) {
      SampleGridViewController("MKMapView", [
        Sample(id: "MKMapView#standard-pins", caption: "standard + marker annotations", width: .full, height: 220) { map(MKStandardMapConfiguration(), pins: true) },
        Sample(id: "MKMapView#satellite", caption: "imagery (satellite)", height: 200) { map(MKImageryMapConfiguration(), span: 0.05) },
        Sample(id: "MKMapView#hybrid", caption: "hybrid", height: 200) { map(MKHybridMapConfiguration(), span: 0.05) },
        Sample(id: "MKMapView#muted", caption: "standard muted, dark", height: 200) {
          let config = MKStandardMapConfiguration(emphasisStyle: .muted)
          let view = map(config, span: 0.08)
          view.overrideUserInterfaceStyle = .dark
          return view
        },
        Sample(id: "MKMapView#realistic", caption: "realistic elevation, pitched", height: 200) {
          let view = map(MKStandardMapConfiguration(elevationStyle: .realistic), span: 0.02)
          view.camera = MKMapCamera(lookingAtCenter: sanFrancisco, fromDistance: 1500, pitch: 60, heading: 45)
          return view
        },
      ])
    }
  }

  static var mapOverlayScreen: CoverageScreen {
    CoverageScreen(id: "uikit.media.map-overlays", components: ["MKMapView"]) {
      SampleGridViewController("MKMapView overlays and controls", [
        Sample(id: "MKMapView#overlays", caption: "MKCircle + MKPolyline overlays", width: .full, height: 300) {
          let view = map(MKStandardMapConfiguration(), span: 0.03)
          view.addOverlay(MKCircle(center: sanFrancisco, radius: 400))
          var points = [sanFrancisco, CLLocationCoordinate2D(latitude: 37.7880, longitude: -122.4010), CLLocationCoordinate2D(latitude: 37.7840, longitude: -122.4080)]
          view.addOverlay(MKPolyline(coordinates: &points, count: points.count))
          return view
        },
        Sample(id: "MKMapView#controls", caption: "compass, scale, pitch controls", width: .full, height: 300) {
          let view = map(MKStandardMapConfiguration(), span: 0.01)
          view.showsScale = true
          view.showsCompass = true
          view.pitchButtonVisibility = .visible
          view.camera = MKMapCamera(lookingAtCenter: sanFrancisco, fromDistance: 1200, pitch: 45, heading: 120)
          return view
        },
      ])
    }
  }

  static let articleHTML = """
  <html><head><meta name="viewport" content="width=device-width, initial-scale=1">
  <style>
  body { font-family: -apple-system; margin: 16px; color: #1d1d1f; }
  h1 { font-size: 24px; margin: 0 0 8px; }
  .hero { height: 90px; border-radius: 12px; background: linear-gradient(135deg, #0072B2, #E69F00); }
  .tag { display: inline-block; padding: 4px 10px; border-radius: 99px; background: #e8f0fe; color: #0b57d0; font-size: 13px; }
  p { line-height: 1.4; }
  @media (prefers-color-scheme: dark) { body { background: #000; color: #f5f5f7; } }
  </style></head><body>
  <h1>Local HTML in WKWebView</h1><span class="tag">no network</span>
  <p>Web content draws out of process, so replay shows a placeholder instead of this text.</p>
  <div class="hero"></div>
  <p>Second paragraph with <b>bold</b>, <i>italic</i> and <a href="#">a link</a>.</p>
  </body></html>
  """

  static let formHTML = """
  <html><head><meta name="viewport" content="width=device-width, initial-scale=1">
  <style>body { font-family: -apple-system; margin: 16px; } input, select, button { font-size: 16px; margin: 6px 0; width: 100%; padding: 8px; }</style>
  </head><body>
  <input type="text" placeholder="Name" value="Ada Lovelace"><input type="checkbox" checked style="width:auto"> Subscribe
  <select><option>Option A</option></select><button>Submit</button>
  </body></html>
  """

  static func webView(_ html: String) -> WKWebView {
    let web = WKWebView()
    web.loadHTMLString(html, baseURL: nil)
    return web
  }

  static var webScreen: CoverageScreen {
    CoverageScreen(id: "uikit.media.web", components: ["WKWebView"], states: [
      CoverageState("loaded", hold: 4),
      CoverageState("scrolled") { controller in
        (controller.sampleView("WKWebView#article") as? WKWebView)?.scrollView.setContentOffset(CGPoint(x: 0, y: 120), animated: true)
      },
    ]) {
      SampleGridViewController("WKWebView", [
        Sample(id: "WKWebView#article", caption: "local HTML article", width: .full, height: 380) { webView(articleHTML).tagged("WKWebView#article") },
        Sample(id: "WKWebView#form", caption: "form controls", width: .full, height: 260) { webView(formHTML) },
      ])
    }
  }

  static var calendarScreen: CoverageScreen {
    CoverageScreen(id: "uikit.media.calendar", components: ["UICalendarView"], states: [
      CoverageState("single-date-decorations"),
      CoverageState("multi-date-tinted") { controller in
        guard let calendar = controller.sampleView("UICalendarView#calendar") as? UICalendarView else { return }
        let selection = UICalendarSelectionMultiDate(delegate: KitCalendarDelegate.shared)
        selection.selectedDates = [5, 6, 7, 18].map { DateComponents(calendar: calendar.calendar, year: 2026, month: 3, day: $0) }
        calendar.selectionBehavior = selection
        calendar.tintColor = .systemGreen
        calendar.fontDesign = .rounded
      },
      CoverageState("week-dark") { controller in
        guard let calendar = controller.sampleView("UICalendarView#calendar") as? UICalendarView else { return }
        calendar.overrideUserInterfaceStyle = .dark
        calendar.backgroundColor = .black
        calendar.layer.cornerRadius = 16
      },
    ]) {
      SampleGridViewController("UICalendarView", [
        Sample(id: "UICalendarView#calendar", caption: "March 2026, single date + decorations", width: .full, height: 460) {
          let calendar = UICalendarView()
          var gregorian = Calendar(identifier: .gregorian)
          gregorian.timeZone = TimeZone(identifier: "America/Los_Angeles")!
          calendar.calendar = gregorian
          calendar.locale = Locale(identifier: "en_US")
          calendar.visibleDateComponents = DateComponents(calendar: gregorian, year: 2026, month: 3, day: 1)
          calendar.availableDateRange = DateInterval(start: gregorian.date(from: DateComponents(year: 2026, month: 3, day: 2))!,
                                                     end: gregorian.date(from: DateComponents(year: 2026, month: 3, day: 28))!)
          calendar.delegate = KitCalendarDelegate.shared
          let selection = UICalendarSelectionSingleDate(delegate: KitCalendarDelegate.shared)
          selection.selectedDate = DateComponents(calendar: gregorian, year: 2026, month: 3, day: 12)
          calendar.selectionBehavior = selection
          return calendar.tagged("UICalendarView#calendar")
        },
      ])
    }
  }

  static func unavailable(_ configuration: UIContentUnavailableConfiguration) -> UIContentUnavailableView {
    UIContentUnavailableView(configuration: configuration)
  }

  static var contentUnavailableScreen: CoverageScreen {
    CoverageScreen(id: "uikit.media.content-unavailable", components: ["UIContentUnavailableView"]) {
      SampleGridViewController("UIContentUnavailableView", [
        Sample(id: "UIContentUnavailableView#empty", caption: "empty(): image, text, button", height: 250) {
          var config = UIContentUnavailableConfiguration.empty()
          config.image = UIImage(systemName: "tray")
          config.text = "No Mail"
          config.secondaryText = "New messages appear here."
          var button = UIButton.Configuration.filled(); button.title = "Compose"
          config.button = button
          return unavailable(config)
        },
        Sample(id: "UIContentUnavailableView#loading", caption: "loading()", height: 250) { unavailable(.loading()) },
        Sample(id: "UIContentUnavailableView#search", caption: "search()", height: 250) { unavailable(.search()) },
        Sample(id: "UIContentUnavailableView#background", caption: "custom background + tint", height: 250) {
          var config = UIContentUnavailableConfiguration.empty()
          config.image = UIImage(systemName: "wifi.slash")
          config.imageProperties.tintColor = .systemOrange
          config.text = "Offline"
          config.secondaryText = "Check your connection."
          config.background.backgroundColor = .secondarySystemBackground
          config.background.cornerRadius = 20
          return unavailable(config)
        },
        Sample(id: "UIContentUnavailableView#dark", caption: "dark, long secondary text", width: .full, height: 160) {
          var config = UIContentUnavailableConfiguration.empty()
          config.image = UIImage(systemName: "lock.fill")
          config.text = "Locked"
          config.secondaryText = "This collection is locked. Ask its owner to share it with you before you can view the items inside."
          let view = unavailable(config)
          view.overrideUserInterfaceStyle = .dark
          view.backgroundColor = .black
          return view
        },
      ])
    }
  }

  static var photoPickerScreen: CoverageScreen {
    CoverageScreen(id: "uikit.media.photo-picker", components: ["PHPickerViewController"], states: [
      CoverageState("presenter"),
      CoverageState("photo-picker", hold: 5) { controller in
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 3
        UIKitKit.present(PHPickerViewController(configuration: config), from: controller, id: "PHPickerViewController#images")
      },
      CoverageState("photo-picker-compact", hold: 5) { controller in
        var config = PHPickerConfiguration()
        config.mode = .compact
        config.selection = .continuous
        let picker = PHPickerViewController(configuration: config)
        if let sheet = picker.sheetPresentationController { sheet.detents = [.medium()] }
        UIKitKit.present(picker, from: controller, id: "PHPickerViewController#compact")
      },
    ]) { UIKitPresentationFamily.presenterScreen("PHPickerViewController (out of process)") }
  }
}
