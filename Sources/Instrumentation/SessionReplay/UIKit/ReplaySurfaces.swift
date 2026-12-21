/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  import UIKit

  /// Content drawn outside the app's view tree, which replay can't rebuild from views and layers.
  enum ReplaySurface: Equatable {
    /// Pixels a GPU renders, such as Metal, OpenGL, SpriteKit, SceneKit or a camera feed.
    case gpu(String)
    /// An `AVPlayerLayer`, whose playback state replay reads.
    case video
    /// A map view, whose camera replay reads and whose annotation views it walks.
    case map

    var label: String {
      switch self {
      case let .gpu(label): label
      case .video: "video"
      case .map: "map"
      }
    }
  }

  /// Finds GPU-drawn surfaces and reads what replay can learn about them: a map's camera, a video's
  /// playback. Classes are looked up by name, so apps
  /// that don't link MapKit, AVFoundation, SpriteKit or SceneKit don't load them.
  @MainActor
  enum ReplaySurfaces {
    /// Views by class name, most specific first.
    private static let viewClasses: [(name: String, surface: ReplaySurface)] = [
      ("MKMapView", .map),
      ("ARSCNView", .gpu("camera")),
      ("RealityKit.ARView", .gpu("reality")),
      ("SCNView", .gpu("scene")),
      ("SKView", .gpu("sprite")),
      ("MTKView", .gpu("metal")),
      ("GLKView", .gpu("opengl")),
    ]

    /// Layers by class name, for surfaces whose view is not one of `viewClasses`.
    private static let layerClasses: [(name: String, surface: ReplaySurface)] = [
      ("AVPlayerLayer", .video),
      ("AVSampleBufferDisplayLayer", .gpu("video")),
      ("CAMetalLayer", .gpu("metal")),
      ("CAEAGLLayer", .gpu("opengl")),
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

    // MARK: - Renderer background

    private static let metalViewClass: AnyClass? = NSClassFromString("MTKView")

    /// The colour a renderer fills its surface with before drawing, read through Key-Value Coding:
    /// a SpriteKit scene's background, a SceneKit scene's background when it is a colour, or a
    /// Metal view's clear colour when the app changed it from the default.
    static func rendererBackground(of surface: ReplaySurface, view: UIView?) -> CGColor? {
      guard let view else { return nil }
      switch surface {
      case .gpu("sprite"):
        return (value(view, "scene") as? NSObject).flatMap { value($0, "backgroundColor") as? UIColor }?.cgColor
      case .gpu("scene"):
        let background = (value(view, "scene") as? NSObject).flatMap { value($0, "background") as? NSObject }
        return background.flatMap { value($0, "contents") }.flatMap(cgColor)
      case .gpu("metal"):
        guard let metalViewClass, view.isKind(of: metalViewClass) else { return nil }
        return (value(view, "clearColor") as? NSValue).flatMap(clearColor)
      default:
        return nil
      }
    }

    private static func cgColor(_ contents: Any) -> CGColor? {
      if let color = contents as? UIColor { return color.cgColor }
      let object = contents as CFTypeRef
      guard CFGetTypeID(object) == CGColor.typeID else { return nil }
      return (object as! CGColor)
    }

    /// An `MTLClearColor` other than MetalKit's default opaque black. The layout is Metal's: red,
    /// green, blue and alpha as doubles.
    private static func clearColor(_ value: NSValue) -> CGColor? {
      struct RawClearColor {
        var red: Double = 0
        var green: Double = 0
        var blue: Double = 0
        var alpha: Double = 1
      }
      guard size(of: value) == MemoryLayout<RawClearColor>.size else { return nil }
      var clear = RawClearColor()
      value.getValue(&clear, size: MemoryLayout<RawClearColor>.size)
      let components = [clear.red, clear.green, clear.blue, clear.alpha]
      guard components.allSatisfy(\.isFinite), components != [0, 0, 0, 1],
            let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
      return CGColor(colorSpace: srgb, components: components.map { CGFloat(min(max($0, 0), 1)) })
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
