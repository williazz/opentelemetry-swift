/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  import UIKit

  /// Content drawn outside the app's view tree, which replay can't rebuild from views and layers.
  enum ReplaySurface: Equatable {
    /// Another process's or engine's content, such as a web view, drawn as a labelled placeholder.
    case opaque(String)
    /// Pixels a GPU renders, such as Metal, OpenGL, SpriteKit or SceneKit. `snapshots` is false for
    /// camera feeds, which never leave the device.
    case gpu(String, snapshots: Bool)
    /// An `AVPlayerLayer`, whose playback state replay reads.
    case video
    /// A map view, whose camera replay reads and whose annotation views it walks.
    case map

    var label: String {
      switch self {
      case let .opaque(label), let .gpu(label, _): label
      case .video: "video"
      case .map: "map"
      }
    }

    var snapshots: Bool {
      switch self {
      case .opaque: false
      case let .gpu(_, snapshots): snapshots
      case .video, .map: true
      }
    }
  }

  /// What replay cheaply reads of a surface's content, to tell when a snapshot of it goes stale.
  enum ReplaySurfaceContent: Equatable {
    /// The drawables a Metal layer has handed out, one per frame it draws.
    case presents(UInt64)
    /// A map's region, type and heading.
    case map(ReplayMapCamera?)
    /// A video's rate, zero unless it plays, and its time.
    case video(rate: Double, time: Int64?)

    /// Whether a surface last read as `old` and now as `new` drew something else in between. A
    /// video changes while it plays even when its time reads the same.
    static func changed(from old: ReplaySurfaceContent?, to new: ReplaySurfaceContent?) -> Bool {
      switch (old, new) {
      case let (.video(_, oldTime), .video(rate, time)): rate != 0 || oldTime != time
      case let (nil, .video(rate, _)): rate != 0
      case (_, nil), (nil, _): false
      default: old != new
      }
    }
  }

  /// Finds GPU-drawn surfaces and reads what replay can learn about them: a map's camera, a video's
  /// playback, and, when opted in, a rate-limited snapshot. Classes are looked up by name, so apps
  /// that don't link MapKit, AVFoundation, SpriteKit or SceneKit don't load them.
  @MainActor
  enum ReplaySurfaces {
    /// Views by class name, most specific first.
    private static let viewClasses: [(name: String, surface: ReplaySurface)] = [
      ("WKWebView", .opaque("web")),
      ("SFSafariView", .opaque("web")),
      ("_UIRemoteView", .opaque("remote")),
      ("MKMapView", .map),
      ("ARSCNView", .gpu("camera", snapshots: false)),
      ("RealityKit.ARView", .gpu("reality", snapshots: false)),
      ("SCNView", .gpu("scene", snapshots: true)),
      ("SKView", .gpu("sprite", snapshots: true)),
      ("MTKView", .gpu("metal", snapshots: true)),
      ("GLKView", .gpu("opengl", snapshots: true)),
    ]

    /// Layers by class name, for surfaces whose view is not one of `viewClasses`.
    private static let layerClasses: [(name: String, surface: ReplaySurface)] = [
      ("AVPlayerLayer", .video),
      ("AVSampleBufferDisplayLayer", .gpu("video", snapshots: true)),
      ("CAMetalLayer", .gpu("metal", snapshots: true)),
      ("CAEAGLLayer", .gpu("opengl", snapshots: true)),
    ]

    private static let resolvedViewClasses: [(AnyClass, ReplaySurface)] =
      viewClasses.compactMap { entry in NSClassFromString(entry.name).map { ($0, entry.surface) } }
    private static let resolvedLayerClasses: [(AnyClass, ReplaySurface)] =
      layerClasses.compactMap { entry in NSClassFromString(entry.name).map { ($0, entry.surface) } }
    private struct ClassPair: Hashable {
      let view: ObjectIdentifier?
      let layer: ObjectIdentifier
    }

    /// Each view and layer class pair's answer, so a walk tests classes once rather than each layer.
    private static var cache: [ClassPair: ReplaySurface?] = [:]

    static func surface(of layer: CALayer, view: UIView?) -> ReplaySurface? {
      let key = ClassPair(view: view.map { ObjectIdentifier(type(of: $0)) }, layer: ObjectIdentifier(type(of: layer)))
      if let cached = cache[key] { return cached }
      let found = view.flatMap { view in resolvedViewClasses.first { view.isKind(of: $0.0) }?.1 }
        ?? resolvedLayerClasses.first { layer.isKind(of: $0.0) }?.1
      cache[key] = .some(found)
      return found
    }

    // MARK: - Maps

    static func mapCamera(of view: UIView) -> ReplayMapCamera? {
      guard let region = value(view, "region") as? NSValue, size(of: region) == 4 * MemoryLayout<Double>.size else { return nil }
      var raw: (Double, Double, Double, Double) = (0, 0, 0, 0)
      region.getValue(&raw, size: MemoryLayout.size(ofValue: raw))
      guard [raw.0, raw.1, raw.2, raw.3].allSatisfy(\.isFinite) else { return nil }
      let camera = value(view, "camera") as? NSObject
      let heading = (camera.flatMap { value($0, "heading") } as? NSNumber)?.doubleValue ?? 0
      let pitch = (camera.flatMap { value($0, "pitch") } as? NSNumber)?.doubleValue ?? 0
      let type: ReplayMapCamera.MapType = switch (value(view, "mapType") as? NSNumber)?.intValue ?? 0 {
      case 1, 3: .satellite
      case 2, 4: .hybrid
      case 5: .muted
      default: .standard
      }
      return ReplayMapCamera(latitude: raw.0, longitude: raw.1, latitudeSpan: raw.2, longitudeSpan: raw.3,
                             heading: heading.isFinite ? heading : 0, pitch: pitch.isFinite ? pitch : 0, mapType: type,
                             isDark: view.traitCollection.userInterfaceStyle == .dark)
    }

    // MARK: - Video

    /// Playback of an `AVPlayerLayer`, read through Key-Value Coding. `frame` is the layer's frame
    /// in screen points; `includesURL` adds the media's address.
    static func video(of layer: CALayer, frame: CGRect, includesURL: Bool, now: Date) -> ReplayVideo? {
      guard let player = value(layer, "player") as? NSObject else { return nil }
      let rate = (value(player, "rate") as? NSNumber)?.doubleValue ?? 0
      let state: ReplayVideo.State = switch (value(player, "timeControlStatus") as? NSNumber)?.intValue ?? 0 {
      case 2: .playing
      case 1: .waiting
      default: .paused
      }
      let item = value(player, "currentItem") as? NSObject
      let time = (value(player, "currentTime") as? NSValue).flatMap(milliseconds)
      let duration = (item.flatMap { value($0, "duration") } as? NSValue).flatMap(milliseconds)
      var videoRect: ReplayRect?
      if let rect = (value(layer, "videoRect") as? NSValue)?.cgRectValue, rect.width > 0, rect.height > 0,
         [rect.minX, rect.minY, rect.width, rect.height].allSatisfy(\.isFinite) {
        videoRect = UIKitCaptureSource.rect(rect.offsetBy(dx: frame.minX, dy: frame.minY))
      }
      var url: String?
      if includesURL, let asset = item.flatMap({ value($0, "asset") }) as? NSObject, let address = value(asset, "URL") as? URL {
        url = publicAddress(address)
      }
      return ReplayVideo(state: state, time: time, anchor: time == nil ? nil : ReplayEncoder.milliseconds(now), duration: duration,
                         rate: state == .playing ? rate : 0, videoRect: videoRect, url: url)
    }

    /// Scheme, host and path of an `http` or `https` address; `nil` for any other.
    static func publicAddress(_ url: URL) -> String? {
      guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https", parts.host != nil else { return nil }
      parts.user = nil
      parts.password = nil
      parts.query = nil
      parts.fragment = nil
      return parts.url?.absoluteString
    }

    /// `CMTime` as milliseconds when valid and finite. The layout is CoreMedia's: value, timescale,
    /// flags, epoch.
    private static func milliseconds(_ value: NSValue) -> Int64? {
      struct RawTime {
        var value: Int64 = 0
        var timescale: Int32 = 0
        var flags: UInt32 = 0
        var epoch: Int64 = 0
      }
      guard size(of: value) == MemoryLayout<RawTime>.size else { return nil }
      var time = RawTime()
      value.getValue(&time, size: MemoryLayout<RawTime>.size)
      let valid: UInt32 = 1, infiniteOrIndefinite: UInt32 = 1 << 2 | 1 << 3 | 1 << 4
      guard time.flags & valid != 0, time.flags & infiniteOrIndefinite == 0, time.timescale > 0 else { return nil }
      let seconds = Double(time.value) / Double(time.timescale)
      guard seconds.isFinite, seconds >= 0 else { return nil }
      return Int64((seconds * 1000).rounded())
    }

    // MARK: - Snapshots

    /// What `surface` shows now, as far as replay can tell cheaply: a Metal layer's frame count, a
    /// map's camera or `video`'s playback; `nil` for surfaces with no such signal, such as OpenGL ES.
    static func content(of surface: ReplaySurface, layer: CALayer, view: UIView?, video: ReplayVideo?) -> ReplaySurfaceContent? {
      switch surface {
      case .map: return view.map { .map(mapCamera(of: $0)) }
      case .video: return video.map { .video(rate: $0.rate, time: $0.time) }
      case .opaque: return nil
      case .gpu:
        guard let metal = layer as? CAMetalLayer ?? layer.sublayers?.lazy.compactMap({ $0 as? CAMetalLayer }).first else { return nil }
        ReplayMetalPresents.install()
        return .presents(ReplayMetalPresents.count(of: metal))
      }
    }

    /// Draws `rect` of `view`, as the screen shows it, into an opaque bitmap of `pixels`, or `nil`
    /// when the screen has nothing to give.
    static func snapshot(of view: UIView, rect: CGRect, pixels: CGSize) -> UIImage? {
      guard rect.width > 0, rect.height > 0, pixels.width >= 1, pixels.height >= 1 else { return nil }
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      let scaleX = pixels.width / rect.width, scaleY = pixels.height / rect.height
      let target = CGRect(x: -rect.minX * scaleX, y: -rect.minY * scaleY,
                          width: view.bounds.width * scaleX, height: view.bounds.height * scaleY)
      var drawn = false
      let image = UIGraphicsImageRenderer(size: pixels, format: format).image { _ in
        drawn = view.drawHierarchy(in: target, afterScreenUpdates: false)
      }
      return drawn ? image : nil
    }

    /// The bitmap size of a snapshot of `size` points.
    static func snapshotPixels(for size: CGSize, capture: ReplayPrivacy.SurfaceCapture, maximumDimension: Int,
                               screenScale: CGFloat) -> CGSize {
      switch capture {
      case .placeholder:
        return .zero
      case .blurred:
        return CGSize(width: max(2, (size.width / 8).rounded(.up)), height: max(2, (size.height / 8).rounded(.up)))
      case .content:
        let scale = min(screenScale, CGFloat(maximumDimension) / max(size.width, size.height))
        return CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
      }
    }

    // MARK: - Key-Value Coding

    /// The value for `key`, or `nil` when the object has no such property, so a renamed private
    /// property can't raise.
    private static func value(_ object: NSObject, _ key: String) -> Any? {
      guard object.responds(to: NSSelectorFromString(key)) else { return nil }
      return object.value(forKey: key)
    }

    private static func size(of value: NSValue) -> Int {
      var size = 0
      NSGetSizeAndAlignment(value.objCType, &size, nil)
      return size
    }
  }
#endif
