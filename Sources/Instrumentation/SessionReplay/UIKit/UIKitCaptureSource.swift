/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  import UIKit
  #if canImport(WebKit)
    import WebKit
  #endif

  /// Walks the foreground scene's windows, views and their plain sublayers in paint order, and
  /// turns what each draws into wireframes in screen points.
  @MainActor
  final class UIKitCaptureSource: ReplayCaptureSource {
    private let config: SessionReplayConfig
    private let touches: @MainActor ([ReplayTouch]) -> Void
    private let clicks: @MainActor (ReplayClick) -> Void
    private var nextId: Int64 = 1
    private var keyboardFrame: CGRect?
    private var wireframes: [CapturedWireframe] = []
    private var images: [Int: UIImage] = [:]
    private var animatedSources: [Int: ReplayAnimatedImage.Source] = [:]
    private var walkStartMs: Int64 = 0
    /// The image last sent for each layer whose `contents` is an app-supplied `CGImage`.
    private var drawnImages: [ObjectIdentifier: DrawnImage] = [:]
    private static var drawsOwnContentByClass: [ObjectIdentifier: Bool] = [:]
    private static var appClasses: [ObjectIdentifier: Bool] = [:]

    struct DrawnImage {
      weak var contents: AnyObject?
      let image: UIImage
    }
    /// The pieces of a stretchable `contents` image, by region, nil where the region shows nothing.
    struct DrawnSlices {
      weak var contents: AnyObject?
      let pieces: [UIImage?]
    }
    private var drawnSlices: [ObjectIdentifier: DrawnSlices] = [:]
    struct ClearContents {
      weak var contents: AnyObject?
      let isClear: Bool
    }
    private var clearContents: [ObjectIdentifier: ClearContents] = [:]
    /// Each layer walked this capture, with the count of wireframes captured before it.
    private var visited: [ObjectIdentifier: Int] = [:]
    /// The wire gradient last read from each gradient layer, reused while the layer's gradient is unchanged.
    private var gradients: [ObjectIdentifier: CachedGradient] = [:]
    /// The wire path last built for each shape layer, reused while its path, style and size are unchanged.
    private var paths: [ObjectIdentifier: CachedPath] = [:]
    /// A label's resolved `backgroundColor`, and the fill a flat label's text wireframe carries this walk.
    private var labelFills: [ObjectIdentifier: CachedLabelFill] = [:]
    private var pendingLabelFill: (label: ObjectIdentifier, fill: ReplayColor)?
    struct CachedLabelFill {
      weak var color: UIColor?
      let style: UIUserInterfaceStyle
      let fill: ReplayColor?
    }
    struct CachedPath {
      let path: CGPath
      let bounds: CGRect
      let size: CGSize
      let stroke: CGColor?
      let fill: CGColor?
      let lineWidth: CGFloat
      let dash: [NSNumber]?
      let fillRule: CAShapeLayerFillRule
      let offset: CGRect?
      let result: ReplayPath?

      init(_ layer: CAShapeLayer, path: CGPath, frame: CGRect, built: (frame: CGRect, path: ReplayPath)?) {
        self.path = path
        bounds = layer.bounds
        size = frame.size
        stroke = layer.strokeColor
        fill = layer.fillColor
        lineWidth = layer.lineWidth
        dash = layer.lineDashPattern
        fillRule = layer.fillRule
        offset = built.map { $0.frame.offsetBy(dx: -frame.minX, dy: -frame.minY) }
        result = built?.path
      }

      func matches(_ layer: CAShapeLayer, frame: CGRect) -> Bool {
        guard let current = layer.path, current === path || current == path else { return false }
        return bounds == layer.bounds && size == frame.size && lineWidth == layer.lineWidth && fillRule == layer.fillRule
          && dash == layer.lineDashPattern && Self.same(stroke, layer.strokeColor) && Self.same(fill, layer.fillColor)
      }

      private static func same(_ a: CGColor?, _ b: CGColor?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return a === b || a == b
        default: return false
        }
      }
    }
    struct CachedGradient {
      let colors: [Any]
      let locations: [NSNumber]?
      let start: CGPoint
      let end: CGPoint
      let type: CAGradientLayerType
      let gradient: ReplayGradient?

      func matches(_ layer: CAGradientLayer) -> Bool {
        guard start == layer.startPoint, end == layer.endPoint, type == layer.type,
              locations == layer.locations, let current = layer.colors, current.count == colors.count else { return false }
        return zip(colors, current).allSatisfy { CFEqual($0 as CFTypeRef, $1 as CFTypeRef) }
      }
    }
    /// Frames of SwiftUI text read from enclosing hosts' display lists, so the bitmap layers that
    /// draw the same text don't also become text bars.
    private var swiftUITextFrames: [CGRect] = []
    /// Frames and opacities of the layers SwiftUI draws text and images into, under the hosts
    /// being walked. A run takes its opacity from the layer that draws it, since a transition can
    /// fade that layer through Core Animation without the display list saying so.
    private var swiftUIRunLayers: [SwiftUIRunLayer] = []
    /// Screen names embedded content chose, by host view, and the main-thread time it took.
    private var embeddedScreens: [ObjectIdentifier: String] = [:]
    private var embeddedMicros = 0

    struct SwiftUIRunLayer {
      let frame: CGRect
      let opacity: Double
      let drawsImage: Bool
      /// Where the layer stands in paint order: the number of wireframes walked before it.
      let paintIndex: Int
    }
    /// Seconds left in this walk for reading SwiftUI text; a read that runs out resumes next walk.
    private var swiftUITextBudget: TimeInterval = 0
    private static let swiftUITextBudgetPerWalk: TimeInterval = 0.006
    /// Whether this walk left a SwiftUI read unfinished for want of budget.
    private var swiftUIReadsUnfinished = false
    /// The privacy in force at each level of the walk: the nearest view override, and the least
    /// role text gets inside a text input, so a field's own labels can't reveal what it holds.
    private var privacyScopes: [(override: ReplayPrivacyOverride?, minimumRole: CapturedWireframe.TextRole)] = []
    /// The secure or sensitive text input being edited, while touches are dropped.
    private weak var sensitiveEditor: UIView?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    private static let maximumDepth = 128
    private lazy var touchObserver = ReplayTouchObserver(onTouches: touches, onClick: clicks) { [weak self] view in
      self?.suppressesTouch(on: view) ?? false
    }
    /// Called when embedded content changes between walks.
    var onChange: (@MainActor () -> Void)?

    /// Out-of-process content, by class name, and the label its placeholder gets.
    private static let opaqueContent: [(name: String, label: String)] = [
      ("WKWebView", "web"),
      ("_UIRemoteView", "remote"),
      ("SFSafariView", "web"),
    ]
    private let opaqueClasses: [(AnyClass, String)]
    /// The views enclosing the layer being walked, so a surface without a background of its own
    /// can take the nearest one's.
    private var viewStack: [UIView] = []
    /// The frames of the map views enclosing the layer being walked. Their tile layers, and their
    /// own views that fill them, are skipped, so only annotations and controls draw over the map.
    private var mapFrames: [CGRect] = []
    /// The playback each video was last sent with, and this walk's.
    private var lastVideos: [Int64: ReplayVideo] = [:]
    private var keptVideos: [Int64: ReplayVideo] = [:]
    /// How far a video's time may stray from where its last record's time and rate put it before
    /// it is sent again.
    private static let videoDriftMilliseconds: Double = 250
    #if canImport(WebKit)
      /// Records pages in web views.
      let webViews: ReplayWebViewBridge
    #endif
    private let reactNativeText = ReactNativeText()
    private let reactNativeSvg = ReactNativeSvg()

    init(config: SessionReplayConfig, touches: @escaping @MainActor ([ReplayTouch]) -> Void,
         clicks: @escaping @MainActor (ReplayClick) -> Void) {
      self.config = config
      self.touches = touches
      self.clicks = clicks
      opaqueClasses = Self.opaqueContent.compactMap { entry in NSClassFromString(entry.name).map { ($0, entry.label) } }
      #if canImport(WebKit)
        webViews = ReplayWebViewBridge(config: config)
      #endif
      #if canImport(SafariServices) && canImport(AuthenticationServices)
        ReplaySystemBrowsers.rememberHosts()
      #endif
      let center = NotificationCenter.default
      for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
          nonisolated(unsafe) let input = note.object as? UIView
          MainActor.assumeIsolated { self?.editingBegan(input) }
        })
      }
      for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
          nonisolated(unsafe) let input = note.object as? UIView
          MainActor.assumeIsolated { self?.editingEnded(input) }
        })
      }
    }

    deinit {
      observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func editingBegan(_ input: UIView?) {
      if let input, ReplaySensitiveText.isSensitive(input) { sensitiveEditor = input }
    }

    func editingEnded(_ input: UIView?) {
      if input === sensitiveEditor { sensitiveEditor = nil }
    }

    /// Whether a touch on `view` is dropped: while a secure or sensitive input is editing, since
    /// taps then may spell out what is typed, and on views hidden from replay.
    func suppressesTouch(on view: UIView?) -> Bool {
      if sensitiveEditor != nil { return true }
      var current = view
      while let candidate = current {
        if candidate.sessionReplayPrivacy == .hide { return true }
        current = candidate.superview
      }
      return false
    }

    func keyboardWillChange(to frame: CGRect?) {
      keyboardFrame = frame
    }

    func capture() -> ReplayCapture? {
      guard let scene = Self.foregroundScene() else { return nil }
      let windows = scene.windows
        .filter { !$0.isHidden && $0.alpha > 0.01 }
        .sorted { $0.windowLevel.rawValue < $1.windowLevel.rawValue }
      guard !windows.isEmpty else { return nil }
      return capture(windows: windows, bounds: scene.coordinateSpace.bounds, scale: Double(scene.screen.scale))
    }

    /// Walks `windows`, bottom first, into one capture.
    func capture(windows: [UIWindow], bounds: CGRect, scale: Double) -> ReplayCapture {
      wireframes.removeAll(keepingCapacity: true)
      privacyScopes.removeAll(keepingCapacity: true)
      images.removeAll(keepingCapacity: true)
      animatedSources.removeAll(keepingCapacity: true)
      walkStartMs = Int64((Date().timeIntervalSince1970 * 1000).rounded())
      visited.removeAll(keepingCapacity: true)
      mapFrames.removeAll(keepingCapacity: true)
      if drawnImages.count > 256 { drawnImages.removeAll(keepingCapacity: true) }
      if drawnSlices.count > 256 { drawnSlices.removeAll(keepingCapacity: true) }
      if clearContents.count > 1024 { clearContents.removeAll(keepingCapacity: true) }
      if gradients.count > 256 { gradients.removeAll(keepingCapacity: true) }
      if paths.count > 256 { paths.removeAll(keepingCapacity: true) }
      reactNativeSvg.beginCapture()
      if labelFills.count > 256 { labelFills.removeAll(keepingCapacity: true) }
      pendingLabelFill = nil
      swiftUITextBudget = Self.swiftUITextBudgetPerWalk
      swiftUIReadsUnfinished = false
      swiftUIRunLayers.removeAll(keepingCapacity: true)
      viewStack.removeAll(keepingCapacity: true)
      mapFrames.removeAll(keepingCapacity: true)
      embeddedScreens.removeAll(keepingCapacity: true)
      embeddedMicros = 0

      for window in windows {
        if config.recordsTouches {
          touchObserver.watch(window)
        }
        let layer = window.layer
        walk(layer: layer, root: layer, origin: window.frame.origin, clip: window.frame, opacity: 1, depth: 0)
      }
      if let keyboardFrame, keyboardFrame.intersects(bounds) {
        wireframes.append(CapturedWireframe(Wireframe(id: 0, kind: .keyboard, frame: Self.rect(keyboardFrame),
                                                      background: ReplayColor(red: 209, green: 212, blue: 219),
                                                      label: "keyboard")))
      }

      let keyWindow = windows.last(where: \.isKeyWindow) ?? windows.last
      let viewport = ReplayViewport(width: Double(bounds.width), height: Double(bounds.height), scale: scale)
      let top = keyWindow.flatMap { Self.topController(of: $0.rootViewController) }
      let embeddedScreen = top?.viewIfLoaded.flatMap { embeddedScreens[ObjectIdentifier($0)] }
      var capture = ReplayCapture(viewport: viewport, screen: embeddedScreen ?? top.map { String(describing: type(of: $0)) },
                                  wireframes: wireframes)
      capture.additionalMainThreadMicros = embeddedMicros
      capture.readsPending = swiftUIReadsUnfinished
      lastVideos = keptVideos
      keptVideos.removeAll(keepingCapacity: true)
      if config.privacy.images == .content, !images.isEmpty {
        let images = images
        let animatedSources = animatedSources
        let maximumDimension = config.maximumImageDimension
        capture.finish = { wireframes in
          for (index, source) in animatedSources where index < wireframes.count {
            wireframes[index].wireframe.asset = ReplayAnimatedImage.asset(for: source)
          }
          return ReplayImageEncoder.resources(for: images, in: &wireframes, maximumDimension: maximumDimension)
        }
      }
      return capture
    }

    // MARK: - Walking

    private func walk(layer modelLayer: CALayer, root: CALayer, origin: CGPoint, clip: CGRect, opacity: Double, depth: Int) {
      guard depth < Self.maximumDepth, !modelLayer.isHidden, modelLayer.opacity > 0.01,
            visited.updateValue(wireframes.count, forKey: ObjectIdentifier(modelLayer)) == nil else { return }
      let view = modelLayer.delegate as? UIView
      if let view, view.isHidden || view.alpha <= 0.01 { return }
      let scoped = view.map(enterPrivacyScope) ?? false
      defer { if scoped { privacyScopes.removeLast() } }
      if let view { viewStack.append(view) }
      defer { if view != nil { viewStack.removeLast() } }
      let layer = modelLayer.presentation() ?? modelLayer
      let rootLayer = modelLayer.presentation() != nil ? (root.presentation() ?? root) : root
      var frame = layer.convert(layer.bounds, to: rootLayer)
      frame = frame.offsetBy(dx: origin.x, dy: origin.y)
      let opacity = opacity * Double(layer.opacity)
      let clipsChildren = modelLayer.masksToBounds
      let visible = Self.drawnFrame(of: layer, frame: frame).intersection(clip)

      var entersMap = false
      defer { if entersMap { mapFrames.removeLast() } }
      if !visible.isNull, !visible.isEmpty {
        if let view, view.sessionReplayPrivacy == .hide {
          append(.placeholder, for: view, slot: 3, frame: frame, clip: clip, opacity: opacity,
                 background: ReplayColor(red: 230, green: 230, blue: 230), label: "hidden")
          return
        }
        let content = view?.sessionReplayContent
        if let content { embeddedMicros += content.walked(capturesImages: config.privacy.images == .content) { [weak self] in self?.onChange?() } }
        let surface = ReplaySurfaces.surface(of: modelLayer, view: view)
        if !mapFrames.isEmpty, case .gpu = surface { return }
        if let view, let content, !content.wireframes.isEmpty {
          drawEmbedded(content, in: view, frame: frame, clip: clip, opacity: opacity)
        } else if let surface {
          drawSurface(surface, layer: modelLayer, view: view, frame: frame, clip: clip, opacity: opacity)
          guard surface == .map else { return }
          mapFrames.append(frame)
          entersMap = true
        } else if let map = mapFrames.last, Self.overlap(of: map, with: frame) > 0.9 {
          // The map's own backdrop, which would cover the map drawn under it.
        } else if let view, let label = opaqueLabel(for: view) {
          #if canImport(SafariServices) && canImport(AuthenticationServices)
            let browser = label == "web" || label == "remote" ? ReplaySystemBrowsers.placeholder(for: view) : nil
          #else
            let browser: (label: String, host: String?)? = nil
          #endif
          append(.placeholder, for: view, slot: 3, frame: frame, clip: clip, opacity: opacity,
                 background: ReplayColor(red: 230, green: 230, blue: 230), label: browser?.label ?? label)
          if let host = browser?.host {
            let font = UIFont.systemFont(ofSize: 15)
            appendText(host, role: .display, for: view, frame: CGRect(x: frame.minX, y: frame.midY + 12, width: frame.width, height: 20),
                       clip: clip, opacity: opacity, color: .darkGray, font: font, alignment: .center, top: false)
            return
          }
          #if canImport(WebKit)
            if let webView = view as? WKWebView {
              webViews.attach(webView, id: identifier(of: view) * 8 + 3, privacy: privacyScopes.last?.override)
            }
          #endif
          return
        } else if let fill = Self.materialFill(of: modelLayer) {
          append(.shape, for: modelLayer, slot: 0, frame: frame, clip: clip, opacity: opacity,
                 background: fill, cornerRadius: Self.backdropCornerRadius(of: modelLayer))
        } else if let view, let radius = Self.materialCornerRadius(of: view, frame: frame) {
          append(.shape, for: view, slot: 0, frame: frame, clip: clip, opacity: opacity,
                 background: vibrantFill(of: view, frame: frame) ?? ReplayColor(red: 250, green: 250, blue: 252, alpha: 235),
                 cornerRadius: radius)
        } else if let shapes = Self.glassShapes(of: modelLayer, frame: frame,
                                                 window: root.bounds.offsetBy(dx: origin.x, dy: origin.y)) {
          let under = Self.portalSource(beside: modelLayer).flatMap { visited[ObjectIdentifier($0)] }
          let fill = glassFill(over: frame, below: under ?? wireframes.count, dark: Self.isDark(modelLayer))
          for shape in shapes {
            let index = append(.shape, for: shape.owner, slot: 0, frame: shape.frame, clip: clip, opacity: opacity, background: fill,
                               cornerRadius: shape.cornerRadius)
            if let index, let under { moveWireframe(at: index, to: under) }
          }
        } else {
          drawShape(of: layer, owner: view ?? modelLayer, frame: frame, clip: clip, opacity: opacity)
        }
        if let view {
          if content == nil, !Self.drawsTextAboveSubviews(view) {
            drawContent(of: view, frame: frame, clip: clip, opacity: opacity)
          }
        } else {
          if Self.isSwiftUIImage(layer) {
            swiftUIRunLayers.append(SwiftUIRunLayer(frame: frame, opacity: opacity, drawsImage: true, paintIndex: wireframes.count))
          } else if Self.isSwiftUIDrawing(layer) {
            swiftUIRunLayers.append(SwiftUIRunLayer(frame: frame, opacity: opacity, drawsImage: false, paintIndex: wireframes.count))
          }
          drawContent(of: layer, owner: modelLayer, frame: frame, clip: clip, opacity: opacity)
        }
      } else if clipsChildren || view?.sessionReplayPrivacy == .hide {
        return
      }
      defer {
        if let view, Self.drawsTextAboveSubviews(view), !visible.isNull, !visible.isEmpty {
          drawContent(of: view, frame: frame, clip: clip, opacity: opacity)
        }
      }

      guard let sublayers = modelLayer.sublayers, !sublayers.isEmpty else { return }
      let childClip = clipsChildren ? clip.intersection(frame) : clip
      if childClip.isNull || childClip.isEmpty { return }
      let swiftUIRuns = view.flatMap { Self.isSwiftUIHost($0) ? SwiftUIDisplayList.runs(in: $0, budget: &swiftUITextBudget, unfinished: &swiftUIReadsUnfinished) : nil } ?? []
      let mark = swiftUITextFrames.count
      let layerMark = swiftUIRunLayers.count
      let swiftUITextInHost = view.map { host in swiftUIRuns.filter { $0.text != nil }.map { $0.frame(in: host) } } ?? []
      swiftUITextFrames.append(contentsOf: swiftUITextInHost.map { $0.offsetBy(dx: frame.minX, dy: frame.minY) })
      for sublayer in Self.paintOrder(sublayers) {
        walk(layer: sublayer, root: root, origin: origin, clip: childClip, opacity: opacity, depth: depth + 1)
      }
      swiftUITextFrames.removeSubrange(mark...)
      if let view, !swiftUIRuns.isEmpty {
        drawSwiftUIRuns(swiftUIRuns, of: view, origin: frame.origin, clip: childClip, opacity: opacity,
                        layers: swiftUIRunLayers[layerMark...])
      }
    }

    /// Opens a privacy scope for a view that sets an override or holds input text; returns whether
    /// it did, so the caller closes it after the view's subtree.
    private func enterPrivacyScope(of view: UIView) -> Bool {
      let inputRole: CapturedWireframe.TextRole? = switch view {
      case let field as UITextField: ReplaySensitiveText.isSensitive(field) ? .secure : .input
      case let textView as UITextView where textView.isEditable || ReplaySensitiveText.isSensitive(textView):
        ReplaySensitiveText.isSensitive(textView) ? .secure : .input
      default: nil
      }
      guard view.sessionReplayPrivacy != nil || inputRole != nil else { return false }
      let outer = privacyScopes.last ?? (override: nil, minimumRole: .none)
      privacyScopes.append((override: view.sessionReplayPrivacy ?? outer.override,
                            minimumRole: max(outer.minimumRole, inputRole ?? .none)))
      return true
    }

    /// Text fields and text views draw their text in private subviews above their background, so
    /// their text wireframe goes after their subviews in paint order.
    private static func drawsTextAboveSubviews(_ view: UIView) -> Bool {
      view is UITextField || view is UITextView
    }

    private func opaqueLabel(for view: UIView) -> String? {
      for (opaqueClass, label) in opaqueClasses where view.isKind(of: opaqueClass as AnyClass) { return label }
      return nil
    }

    // MARK: - Surfaces

    /// Draws a surface the view tree can't describe: a map with its type, and its camera when opted
    /// in, a video with its playback, or a labelled placeholder.
    private func drawSurface(_ surface: ReplaySurface, layer: CALayer, view: UIView?, frame: CGRect, clip: CGRect, opacity: Double) {
      let owner: AnyObject = view ?? layer
      let id = identifier(of: owner) * 8 + 3
      let override = privacyScopes.last?.override
      let masked = override == .mask || override == .hide
      var map: ReplayMap?
      var video: ReplayVideo?
      if !masked {
        if surface == .map, let view { map = ReplayMaps.map(of: view, includesCamera: config.privacy.maps == .camera) }
        if surface == .video {
          video = ReplaySurfaces.video(of: layer, frame: frame, includesURL: config.privacy.video == .source, now: Date())
            .map { steadied($0, id: id) }
        }
      }
      append(.placeholder, id: id, frame: frame, clip: clip, opacity: opacity,
             background: surfaceBackground(surface, layer: layer, view: view), label: surface.label, map: map, video: video)
    }

    /// The video as last sent while it plays on as that record said, so steady playback sends no
    /// mutation each walk; `video` itself when anything else changed.
    private func steadied(_ video: ReplayVideo, id: Int64) -> ReplayVideo {
      var result = video
      if let last = lastVideos[id], let lastTime = last.time, let lastAnchor = last.anchor, let time = video.time,
         let anchor = video.anchor {
        var comparable = last
        comparable.time = video.time
        comparable.anchor = video.anchor
        let expected = Double(lastTime) + last.rate * Double(anchor - lastAnchor)
        if comparable == video, abs(Double(time) - expected) < Self.videoDriftMilliseconds { result = last }
      }
      keptVideos[id] = result
      return result
    }

    /// The colour the surface's renderer clears to, else the surface's own opaque background, or its
    /// view's or nearest enclosing view's, which shows before the first frame and around a
    /// letterboxed picture; else, for Metal, a neutral grey.
    private func surfaceBackground(_ surface: ReplaySurface, layer: CALayer, view: UIView?) -> ReplayColor? {
      let candidates = [ReplaySurfaces.rendererBackground(of: surface, view: view), layer.backgroundColor, view?.backgroundColor?.cgColor, viewStack.last(where: { $0 !== view })?.backgroundColor?.cgColor]
      for candidate in candidates {
        if let color = candidate.flatMap(Self.color), color.isVisible { return color }
      }
      return surface == .gpu("metal") ? Self.unknownMetalBackground : nil
    }

    /// The fill for a Metal surface whose colour no API exposes, such as Flutter's or a custom
    /// engine's: the neutral grey placeholders carried before surfaces read their own colours.
    private static let unknownMetalBackground = ReplayColor(red: 230, green: 230, blue: 230)

    private func drawShape(of layer: CALayer, owner: AnyObject, frame: CGRect, clip: CGRect, opacity: Double) {
      guard Self.compositesNormally(layer), layer.filters?.isEmpty ?? true else { return }
      var background = layer.backgroundColor.flatMap(Self.color)
      let borderWidth = Double(layer.borderWidth)
      let border = borderWidth > 0 ? layer.borderColor.flatMap(Self.color) : nil
      if background?.isVisible != true, let label = owner as? UILabel, let fill = labelFill(label) {
        if layer.cornerRadius > 0 || border?.isVisible == true {
          background = fill
        } else {
          pendingLabelFill = (ObjectIdentifier(label), fill)
        }
      }
      var fill = background?.isVisible == true ? background : nil
      let shape = layer as? CAShapeLayer
      let shapeFill = shape.flatMap { $0.path == nil ? nil : $0.fillColor.flatMap(Self.color) }.flatMap { $0.isVisible ? $0 : nil }
      let path = shape.flatMap { cachedPath(of: $0, frame: frame) }
      let gradient = (layer as? CAGradientLayer).flatMap(cachedGradient(of:))
      if fill == nil, let gradient, gradient.isOpaque { fill = gradient.averageColor }
      let ownBox = fill != nil || border?.isVisible == true || gradient != nil
      if ownBox {
        append(.shape, for: owner, slot: 0, frame: frame, clip: clip, opacity: opacity, background: fill,
               borderColor: border, borderWidth: borderWidth, cornerRadius: Double(layer.cornerRadius), gradient: gradient)
      }
      if let path {
        append(.shape, for: owner, slot: ownBox ? 5 : 0, frame: path.frame, clip: clip, opacity: opacity,
               background: ownBox ? nil : shapeFill, cornerRadius: path.frame == frame ? Double(layer.cornerRadius) : 0,
               path: path.path)
      } else if !ownBox, let shapeFill {
        append(.shape, for: owner, slot: 0, frame: frame, clip: clip, opacity: opacity, background: shapeFill,
               cornerRadius: Double(layer.cornerRadius))
      }
    }

    private func cachedPath(of layer: CAShapeLayer, frame: CGRect) -> (frame: CGRect, path: ReplayPath)? {
      guard let cgPath = layer.path else { return nil }
      let key = ObjectIdentifier(layer.model())
      if let cached = paths[key], cached.matches(layer, frame: frame) {
        guard let offset = cached.offset, let result = cached.result else { return nil }
        return (offset.offsetBy(dx: frame.minX, dy: frame.minY), result)
      }
      let built = Self.path(of: layer, frame: frame)
      paths[key] = CachedPath(layer, path: cgPath, frame: frame, built: built)
      return built
    }

    /// Where a layer draws: its frame, or for a shape layer with no size, its path's box.
    static func drawnFrame(of layer: CALayer, frame: CGRect) -> CGRect {
      guard frame.isEmpty, let shape = layer as? CAShapeLayer, let path = path(of: shape, frame: frame) else { return frame }
      return path.frame
    }

    /// The path a shape layer draws, in points from the returned frame's origin: the layer's frame, or
    /// the path's own bounds, stroke included, when the layer has no size. `nil` when it draws nothing.
    static func path(of layer: CAShapeLayer, frame: CGRect) -> (frame: CGRect, path: ReplayPath)? {
      guard let cgPath = layer.path, !cgPath.isEmpty else { return nil }
      let stroke = layer.strokeColor.flatMap(Self.color).flatMap { $0.isVisible && layer.lineWidth > 0 ? $0 : nil }
      let fill = layer.fillColor.flatMap(Self.color).flatMap { $0.isVisible ? $0 : nil }
      guard stroke != nil || fill != nil else { return nil }
      let bounds = layer.bounds
      let scaleX = bounds.width > 0 ? frame.width / bounds.width : 1
      let scaleY = bounds.height > 0 ? frame.height / bounds.height : 1
      var origin = CGPoint(x: bounds.minX, y: bounds.minY)
      var target = frame
      if bounds.width <= 0 || bounds.height <= 0 {
        let inset = -CGFloat(stroke == nil ? 0 : layer.lineWidth / 2)
        let box = cgPath.boundingBoxOfPath.insetBy(dx: inset, dy: inset)
        guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite else { return nil }
        origin = box.origin
        target = CGRect(x: frame.minX + (box.minX - bounds.minX), y: frame.minY + (box.minY - bounds.minY),
                        width: box.width, height: box.height)
      }
      let d = svgPath(cgPath, origin: origin, scaleX: Double(scaleX), scaleY: Double(scaleY))
      let dash = (layer.lineDashPattern ?? []).map { $0.doubleValue * Double(scaleX) }
      return (target, ReplayPath(d: d, fill: fill, stroke: stroke, lineWidth: Double(layer.lineWidth) * Double(scaleX),
                                 dash: dash, evenOdd: layer.fillRule == .evenOdd))
    }

    /// SVG path data for `path`, or `nil` past `ReplayPath.maximumElements` elements.
    static func svgPath(_ path: CGPath, origin: CGPoint, scaleX: Double, scaleY: Double) -> String? {
      var out = ""
      var count = 0
      var overflow = false
      func coordinate(_ value: Double) {
        let halves = (value * 2).rounded()
        guard halves.isFinite, abs(halves) < 1e9 else { overflow = true; return }
        let whole = Int64(halves) / 2
        if Int64(halves) % 2 == 0 { out += String(whole) } else { out += (halves < 0 && whole == 0 ? "-0" : String(whole)) + ".5" }
      }
      func point(_ p: CGPoint) {
        coordinate((Double(p.x) - Double(origin.x)) * scaleX)
        out += " "
        coordinate((Double(p.y) - Double(origin.y)) * scaleY)
      }
      path.applyWithBlock { pointer in
        guard !overflow else { return }
        count += 1
        if count > ReplayPath.maximumElements { overflow = true; return }
        let element = pointer.pointee
        let points = element.points
        switch element.type {
        case .moveToPoint: out += "M"; point(points[0])
        case .addLineToPoint: out += "L"; point(points[0])
        case .addQuadCurveToPoint: out += "Q"; point(points[0]); out += " "; point(points[1])
        case .addCurveToPoint: out += "C"; point(points[0]); out += " "; point(points[1]); out += " "; point(points[2])
        case .closeSubpath: out += "Z"
        @unknown default: overflow = true
        }
      }
      return overflow || out.isEmpty ? nil : out
    }

    /// The gradient a gradient layer draws, or `nil` when it draws nothing visible.
    private func cachedGradient(of layer: CAGradientLayer) -> ReplayGradient? {
      let key = ObjectIdentifier(layer.model())
      if let cached = gradients[key], cached.matches(layer) { return cached.gradient }
      let gradient = Self.gradient(of: layer)
      gradients[key] = CachedGradient(colors: layer.colors ?? [], locations: layer.locations, start: layer.startPoint,
                                      end: layer.endPoint, type: layer.type, gradient: gradient)
      return gradient
    }

    static func gradient(of layer: CAGradientLayer) -> ReplayGradient? {
      guard let values = layer.colors, !values.isEmpty else { return nil }
      var colors: [ReplayColor] = []
      for value in values {
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == CGColor.typeID, let color = Self.color(object as! CGColor) else { return nil }
        colors.append(color)
      }
      guard colors.contains(where: \.isVisible) else { return nil }
      let kind: ReplayGradient.Kind
      switch layer.type {
      case .radial: kind = .radial
      case .conic: kind = .conic
      default: kind = .axial
      }
      return ReplayGradient(kind: kind, colors: colors, locations: layer.locations?.map(\.doubleValue),
                            startX: Double(layer.startPoint.x), startY: Double(layer.startPoint.y),
                            endX: Double(layer.endPoint.x), endY: Double(layer.endPoint.y))
    }

    private func drawContent(of view: UIView, frame: CGRect, clip: CGRect, opacity: Double) {
      switch view {
      case let label as UILabel:
        let value = label.attributedText?.string ?? label.text ?? ""
        let fill = pendingLabelFill?.label == ObjectIdentifier(label) ? pendingLabelFill?.fill : nil
        pendingLabelFill = nil
        guard !value.isEmpty, let font = label.font else {
          if let fill { append(.shape, for: view, slot: 0, frame: frame, clip: clip, opacity: opacity, background: fill) }
          return
        }
        appendText(value, role: .display, for: view, frame: frame, clip: clip, opacity: opacity, background: fill, color: label.textColor,
                   font: font, alignment: label.textAlignment, top: false, lines: label.numberOfLines,
                   minimumScaleFactor: label.adjustsFontSizeToFitWidth ? Double(label.minimumScaleFactor) : nil,
                   truncation: Self.truncation(label.lineBreakMode))
      case let field as UITextField:
        let value = field.text ?? ""
        let font = field.font ?? .systemFont(ofSize: 17)
        let textFrame = field.textRect(forBounds: field.bounds).offsetBy(dx: frame.minX, dy: frame.minY)
        guard !value.isEmpty else { return }
        appendText(value, role: ReplaySensitiveText.isSensitive(field) ? .secure : .input, for: view, frame: textFrame, clip: clip,
                   opacity: opacity, color: field.textColor, font: font, alignment: field.textAlignment, top: false)
      case let textView as UITextView:
        let value = textView.text ?? ""
        guard !value.isEmpty else { return }
        let inset = textView.textContainerInset
        let visibleText = CGRect(x: frame.minX + inset.left, y: frame.minY + inset.top - textView.contentOffset.y,
                                 width: frame.width - inset.left - inset.right, height: textView.contentSize.height)
        appendText(value, role: ReplaySensitiveText.isSensitive(textView) ? .secure : textView.isEditable ? .input : .display, for: view, frame: visibleText,
                   clip: clip.intersection(frame), opacity: opacity, color: textView.textColor,
                   font: textView.font ?? .systemFont(ofSize: 17), alignment: textView.textAlignment, top: true, lines: 0)
      case let imageView as UIImageView:
        guard let image = imageView.image else { return }
        let tint = image.isSymbolImage ? Self.color(imageView.tintColor.cgColor) : nil
        let index = append(.image, for: view, slot: 2, frame: frame, clip: clip, opacity: opacity, background: tint,
                           label: image.isSymbolImage ? "icon" : Self.contentModeLabel(imageView.contentMode))
        let tinted = image.isSymbolImage || image.renderingMode == .alwaysTemplate
        if config.privacy.images == .content, let index {
          images[index] = tinted ? image.withTintColor(imageView.tintColor) : image
          animatedSources[index] = ReplayAnimatedImage.source(of: imageView, image: image, nowMs: walkStartMs)
        }
      case let toggle as UISwitch:
        let on = toggle.isOn
        let track = on ? (toggle.onTintColor ?? .systemGreen) : .systemGray5
        append(.shape, for: view, slot: 1, frame: frame, clip: clip, opacity: opacity,
               background: Self.color(track.cgColor), cornerRadius: Double(frame.height / 2))
      default:
        if reactNativeSvg.isCanvas(view) {
          let canvasClip = clip.intersection(frame)
          for shape in reactNativeSvg.shapes(in: view) {
            let shapeFrame = shape.frame.offsetBy(dx: frame.minX, dy: frame.minY)
            switch shape.content {
            case let .path(path):
              append(.shape, for: shape.node, slot: 6, frame: shapeFrame, clip: canvasClip, opacity: opacity * shape.opacity, path: path)
            case let .text(text):
              append(.text, for: shape.node, slot: 1, frame: shapeFrame, clip: canvasClip, opacity: opacity * shape.opacity,
                     text: text, role: .display)
            }
          }
          return
        }
        guard let paragraph = reactNativeText.paragraph(of: view) else {
          if Self.drawsOwnContent(view), !reactNativeText.drawsParagraph(of: view) {
            appendDrawn(view.layer, owner: view, frame: frame, clip: clip, opacity: opacity,
                        background: view.backgroundColor.flatMap { Self.color($0.cgColor) },
                        sendsContents: !Self.paintsItself(type(of: view)))
          }
          return
        }
        guard paragraph.text.length > 0 else { return }
        let origin = CGPoint(x: frame.minX + paragraph.contentFrame.minX, y: frame.minY + paragraph.contentFrame.minY)
        let lines = reactNativeText.lines(of: paragraph, in: view)
        let ids = lineIdentifiers(of: view, count: lines.count)
        for (line, id) in zip(lines, ids) {
          let lineFrame = line.frame.offsetBy(dx: origin.x, dy: origin.y)
          if ReactNativeText.isIconGlyphs(line.text.string) {
            let index = append(.image, id: id, frame: lineFrame, clip: clip, opacity: opacity, label: "icon")
            if config.privacy.images == .content, let index {
              images[index] = reactNativeText.image(of: line, in: view)
            }
            continue
          }
          var text = Self.replayText(line.text, in: view, frame: lineFrame, wraps: false)
          text.fitsFrameWidth = true
          append(.text, id: id, frame: lineFrame, clip: clip, opacity: opacity, text: text, role: .display)
        }
      }
    }

    /// Whether an app view paints its own bitmap by overriding `draw(_:)`, or shows a `CGImage` set on
    /// its layer's `contents`.
    private static func drawsOwnContent(_ view: UIView) -> Bool {
      guard let contents = view.layer.contents else { return false }
      let cls: AnyClass = type(of: view)
      if paintsItself(cls) { return true }
      return CFGetTypeID(contents as CFTypeRef) == CGImage.typeID && (cls == UIView.self || isAppClass(cls))
    }

    /// Whether an app view class paints itself by overriding `draw(_:)`. Its layer's `contents` is then
    /// its backing store, a rendering of app UI, which replay never sends.
    private static func paintsItself(_ cls: AnyClass) -> Bool {
      if let known = drawsOwnContentByClass[ObjectIdentifier(cls)] { return known }
      let selector = #selector(UIView.draw(_:))
      let overrides = class_getInstanceMethod(cls, selector).map(method_getImplementation)
        != class_getInstanceMethod(UIView.self, selector).map(method_getImplementation)
      let result = overrides && isAppClass(cls)
      drawsOwnContentByClass[ObjectIdentifier(cls)] = result
      return result
    }

    /// Whether a plain layer the app made shows a `CGImage` through `contents`.
    private static func showsAppImage(_ layer: CALayer) -> Bool {
      guard let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return false }
      if layer.delegate is UIView { return false }
      return type(of: layer) == CALayer.self || isAppClass(type(of: layer))
    }

    private static func isAppClass(_ cls: AnyClass) -> Bool {
      if let known = appClasses[ObjectIdentifier(cls)] { return known }
      let path = Bundle(for: cls).bundlePath
      let result = !path.contains("/System/Library/") && !path.hasPrefix("/usr/lib")
      appClasses[ObjectIdentifier(cls)] = result
      return result
    }

    /// Sends a layer that shows its own contents as an image wireframe labelled `drawn`. Only an app-supplied
    /// `CGImage` is ever sent, under the image rule; a view that paints itself in `draw(_:)` stays a placeholder,
    /// since replay is logs-only and never rasterises the app's UI.
    private func appendDrawn(_ layer: CALayer, owner: AnyObject, frame: CGRect, clip: CGRect, opacity: Double,
                             background: ReplayColor?, sendsContents: Bool = true) {
      let visibleBackground = background.flatMap { $0.isVisible ? $0 : nil }
      let forcesMask = privacyScopes.last?.override == .mask || privacyScopes.last?.override == .hide
      if sendsContents, let contents = layer.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
        let image = contents as! CGImage
        if visibleBackground == nil, showsNothing(layer, image: image) { return }
        if visibleBackground == nil, config.privacy.images == .content, !forcesMask,
           let regions = Self.stretchRegions(of: layer, image: image, in: frame) {
          appendStretched(layer, image: image, regions: regions, owner: owner, clip: clip, opacity: opacity)
          return
        }
      }
      guard let index = append(.image, for: owner, slot: 4, frame: frame, clip: clip, opacity: opacity,
                               background: visibleBackground, label: "drawn") else { return }
      guard sendsContents, config.privacy.images == .content, !forcesMask, let contents = layer.contents,
            CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return }
      let key = ObjectIdentifier(layer)
      if let cached = drawnImages[key], cached.contents === (contents as AnyObject) {
        images[index] = cached.image
        return
      }
      let image = UIImage(cgImage: contents as! CGImage, scale: layer.contentsScale, orientation: .up)
      drawnImages[key] = DrawnImage(contents: contents as AnyObject, image: image)
      images[index] = image
    }

    /// Sends a stretchable `contents` image as CALayer draws it: each region of the nine its `contentsCenter`
    /// makes is its own `drawn` image over the frame it covers, so a viewer that stretches an image to its frame
    /// keeps corners at their size and stretches edges along one axis. Regions that show nothing are not sent.
    private func appendStretched(_ layer: CALayer, image: CGImage, regions: [StretchRegion], owner: AnyObject,
                                 clip: CGRect, opacity: Double) {
      let key = ObjectIdentifier(layer)
      let pieces: [UIImage?]
      if let cached = drawnSlices[key], cached.contents === (image as AnyObject) {
        pieces = cached.pieces
      } else {
        pieces = regions.map { region in
          guard let piece = image.cropping(to: region.source), !Self.isClear(piece) else { return nil }
          return UIImage(cgImage: piece, scale: layer.contentsScale, orientation: .up)
        }
        drawnSlices[key] = DrawnSlices(contents: image as AnyObject, pieces: pieces)
      }
      let ids = stretchIdentifiers(of: owner)
      for (position, region) in regions.enumerated() {
        guard let piece = pieces[position],
              let index = append(.image, id: ids[position], frame: region.destination, clip: clip, opacity: opacity,
                                 label: "drawn") else { continue }
        images[index] = piece
      }
    }

    /// Whether a layer's `contents` image is fully transparent, read once per image.
    private func showsNothing(_ layer: CALayer, image: CGImage) -> Bool {
      let key = ObjectIdentifier(layer)
      if let cached = clearContents[key], cached.contents === (image as AnyObject) { return cached.isClear }
      let clear = Self.isClear(image)
      clearContents[key] = ClearContents(contents: image as AnyObject, isClear: clear)
      return clear
    }

    struct StretchRegion {
      let source: CGRect
      let destination: CGRect
    }

    /// The nine regions of a layer whose `contentsCenter` makes its image stretchable, under the default
    /// `resize` gravity and full `contentsRect`, each with its source rectangle in image pixels and the frame it
    /// is drawn over. Nil when the image stretches as a whole.
    static func stretchRegions(of layer: CALayer, image: CGImage, in frame: CGRect) -> [StretchRegion]? {
      let center = layer.contentsCenter
      guard center != CGRect(x: 0, y: 0, width: 1, height: 1), layer.contentsGravity == .resize,
            layer.contentsRect == CGRect(x: 0, y: 0, width: 1, height: 1), layer.contentsScale > 0 else { return nil }
      let scale = layer.contentsScale
      func cuts(_ length: Int, _ start: CGFloat, _ end: CGFloat) -> [CGFloat] {
        let total = CGFloat(length)
        let low = min(max((start * total).rounded(), 0), total)
        return [0, low, min(max((end * total).rounded(), low), total), total]
      }
      func spans(_ source: [CGFloat], _ origin: CGFloat, _ extent: CGFloat) -> [CGFloat] {
        let lead = source[1] / scale
        let trail = (source[3] - source[2]) / scale
        let fit = lead + trail > extent ? extent / (lead + trail) : 1
        return [origin, origin + lead * fit, origin + extent - trail * fit, origin + extent]
      }
      let sx = cuts(image.width, center.minX, center.maxX)
      let sy = cuts(image.height, center.minY, center.maxY)
      let dx = spans(sx, frame.minX, frame.width)
      let dy = spans(sy, frame.minY, frame.height)
      var regions: [StretchRegion] = []
      for row in 0 ..< 3 {
        for column in 0 ..< 3 {
          let source = CGRect(x: sx[column], y: sy[row], width: sx[column + 1] - sx[column], height: sy[row + 1] - sy[row])
          let destination = CGRect(x: dx[column], y: dy[row], width: dx[column + 1] - dx[column], height: dy[row + 1] - dy[row])
          regions.append(StretchRegion(source: source, destination: destination))
        }
      }
      return regions
    }

    /// Whether every pixel of a small image is fully transparent, so drawing it shows nothing. Images over
    /// 256 × 256 pixels are not read and count as visible.
    static func isClear(_ image: CGImage) -> Bool {
      let width = image.width, height = image.height
      guard width > 0, height > 0, width * height <= 65536 else { return width == 0 || height == 0 }
      var pixels = [UInt8](repeating: 0, count: width * height * 4)
      let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return true
      }
      guard drawn else { return false }
      return !stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] != 0 }
    }

    private nonisolated(unsafe) static var stretchIdentifiersKey: UInt8 = 0

    /// Stable ids for the nine regions of a stretchable image: the owner's drawn slot for the first, and ids
    /// kept on the owner for the rest.
    private func stretchIdentifiers(of owner: AnyObject) -> [Int64] {
      if let kept = objc_getAssociatedObject(owner, &Self.stretchIdentifiersKey) as? [Int64] { return kept }
      var ids = [identifier(of: owner) * 8 + 4]
      for _ in 1 ..< 9 {
        nextId += 1
        ids.append(nextId * 8 + 4)
      }
      objc_setAssociatedObject(owner, &Self.stretchIdentifiersKey, ids, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      return ids
    }

    private func drawContent(of layer: CALayer, owner: CALayer, frame: CGRect, clip: CGRect, opacity: Double) {
      if Self.showsAppImage(layer) {
        appendDrawn(layer, owner: owner, frame: frame, clip: clip, opacity: opacity,
                    background: layer.backgroundColor.flatMap { Self.color($0) })
        return
      }
      if layer.contents != nil, Self.isSwiftUIDrawing(layer) {
        // SwiftUI draws text, and some images, into a bitmap. Text its host's display list already
        // gave is skipped; anything else stays a masked text bar sized to the layer.
        if swiftUITextFrames.contains(where: { Self.overlap(of: frame, with: $0) > 0.5 }) { return }
        let size = Double(min(34, max(9, frame.height * 0.7)))
        let length = max(1, Int(Double(frame.width) / (size * 0.5)))
        append(.text, for: owner, slot: 1, frame: frame, clip: clip, opacity: opacity,
               text: ReplayText(value: nil, maskedLength: length, color: nil, fontSize: size,
                                maximumLines: frame.height > size * 1.8 ? 0 : 1),
               label: "drawn")
        return
      }
      guard let textLayer = layer as? CATextLayer else { return }
      let value = (textLayer.string as? String) ?? (textLayer.string as? NSAttributedString)?.string ?? ""
      guard !value.isEmpty else { return }
      let color = textLayer.foregroundColor.flatMap(Self.color)
      append(.text, for: owner, slot: 1, frame: frame, clip: clip, opacity: opacity,
             text: ReplayText(value: value, color: color, fontSize: Double(textLayer.fontSize)), role: .display)
    }

    /// Text and image runs from a SwiftUI host's display list, painted above the host's layers, except
    /// an image drawn by a layer of its own, which takes that layer's place so what the host draws over
    /// it, such as a scrim, stays over it.
    private func drawSwiftUIRuns(_ runs: [SwiftUIDisplayList.Run], of host: UIView, origin: CGPoint, clip: CGRect,
                                 opacity: Double, layers: ArraySlice<SwiftUIRunLayer>) {
      let hostDrawsImageLayers = layers.contains(where: \.drawsImage)
      let hostDrawsTextLayers = layers.contains { !$0.drawsImage }
      let hostId = identifier(of: host)
      var used = Set<Int64>()
      var placements: [(index: Int, before: Int)] = []
      defer { placeWireframes(placements) }
      for (index, run) in runs.enumerated() {
        var id = Self.swiftUIRunIdBase | hostId << 32 | (run.key & 0xFFFF_FFFF)
        if !used.insert(id).inserted {
          id = Self.swiftUIRunIdBase | hostId << 32 | 1 << 31 | Int64(index & 0x7FFF_FFFF)
          used.insert(id)
        }
        let frame = run.frame(in: host).offsetBy(dx: origin.x, dy: origin.y)
        if case let .glassTint(tint, radius) = run.content {
          append(.shape, id: id, frame: frame, clip: clip, opacity: opacity * run.opacity,
                 background: Self.color(tint.resolvedColor(with: host.traitCollection).cgColor), cornerRadius: Double(radius))
          continue
        }
        let isImage = run.text == nil
        let drawn = layers.lazy.filter { $0.drawsImage == isImage }
          .map { (layer: $0, inside: Self.overlap(of: frame, with: $0.frame), covers: Self.overlap(of: $0.frame, with: frame)) }
          .filter { max($0.inside, $0.covers) > 0.5 }
          .max { min($0.inside, $0.covers) < min($1.inside, $1.covers) }?.layer
        if drawn == nil, isImage ? hostDrawsImageLayers : hostDrawsTextLayers { continue }
        let runOpacity = drawn?.opacity ?? opacity * run.opacity
        switch run.content {
        case let .text(text):
          drawSwiftUIText(text, id: id, of: host, frame: frame, clip: clip, opacity: runOpacity)
        case let .image(image, tint):
          let index = append(.image, id: id, frame: frame, clip: clip, opacity: runOpacity)
          if config.privacy.images == .content, let index { images[index] = swiftUIImage(image, tint: tint) }
          if let index, let drawn { placements.append((index, drawn.paintIndex)) }
        case .glassTint:
          continue
        }
      }
    }

    /// One `UIImage` per bitmap and tint, so the encoder's cache recognises an image it already sent.
    private let swiftUIImages = NSMapTable<AnyObject, SwiftUIImageBox>.weakToStrongObjects()

    final class SwiftUIImageBox {
      let tint: UIColor?
      let image: UIImage
      init(tint: UIColor?, image: UIImage) {
        self.tint = tint
        self.image = image
      }
    }

    private func swiftUIImage(_ bitmap: CGImage, tint: UIColor?) -> UIImage {
      if let box = swiftUIImages.object(forKey: bitmap), box.tint == tint { return box.image }
      let plain = UIImage(cgImage: bitmap)
      let image = tint.map { plain.withRenderingMode(.alwaysTemplate).withTintColor($0) } ?? plain
      swiftUIImages.setObject(SwiftUIImageBox(tint: tint, image: image), forKey: bitmap)
      return image
    }

    private func drawSwiftUIText(_ run: NSAttributedString, id: Int64, of host: UIView, frame: CGRect, clip: CGRect, opacity: Double) {
      append(.text, id: id, frame: frame, clip: clip, opacity: opacity, text: Self.replayText(run, in: host, frame: frame), role: .display)
    }

    /// Display text drawn from an attributed string, styled by its first character's attributes.
    /// Unless `wraps` says, it wraps when its frame is taller than one and a half lines.
    static func replayText(_ run: NSAttributedString, in view: UIView, frame: CGRect, wraps: Bool? = nil) -> ReplayText {
      let attributes = run.attributes(at: 0, effectiveRange: nil)
      let font = (attributes[.font] as? UIFont) ?? .systemFont(ofSize: 17)
      let color = (attributes[.foregroundColor] as? UIColor).map { $0.resolvedColor(with: view.traitCollection).cgColor }
      let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle
      let wraps = wraps ?? (frame.height > font.lineHeight * 1.5)
      let base = color.flatMap(Self.color)
      var colorRuns: [ReplayText.ColorRun] = []
      run.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: run.length)) { value, range, _ in
        guard let runColor = (value as? UIColor).flatMap({ Self.color($0.resolvedColor(with: view.traitCollection).cgColor) }),
              runColor != base else { return }
        colorRuns.append(ReplayText.ColorRun(start: range.location, length: range.length, color: runColor))
      }
      return ReplayText(value: run.string, color: base, fontSize: Double(font.pointSize),
                        isBold: font.fontDescriptor.symbolicTraits.contains(.traitBold), weight: Self.weight(of: font),
                        alignment: Self.alignment(paragraph?.alignment ?? .natural, in: view),
                        isTopAligned: wraps, maximumLines: wraps ? 0 : 1, family: Self.family(of: font),
                        colorRuns: colorRuns, minimumScaleFactor: wraps ? nil : Self.shrink(of: frame, lineHeight: font.lineHeight),
                        truncation: paragraph.flatMap { Self.truncation($0.lineBreakMode) })
    }

    /// Sublayers in the order Core Animation composites them: by `zPosition`, then by index.
    /// React Native puts a view's background in a sublayer at `zPosition` -1024 when its borders
    /// differ, after its children in the array but behind them on screen.
    static func paintOrder(_ sublayers: [CALayer]) -> [CALayer] {
      guard sublayers.contains(where: { $0.zPosition != 0 }) else { return sublayers }
      return sublayers.enumerated()
        .sorted { ($0.element.zPosition, $0.offset) < ($1.element.zPosition, $1.offset) }
        .map(\.element)
    }

    /// The scale SwiftUI drew a one-line run at, when `minimumScaleFactor` shrank it: its frame is
    /// shorter than a line of its font. `nil` when it is a full line high.
    static func shrink(of frame: CGRect, lineHeight: CGFloat) -> Double? {
      guard lineHeight > 0, frame.height > 0, frame.height < lineHeight * 0.95 else { return nil }
      return max(0.05, (Double(frame.height / lineHeight) * 20).rounded(.down) / 20)
    }

    static func truncation(_ mode: NSLineBreakMode) -> ReplayText.Truncation? {
      switch mode {
      case .byTruncatingHead: return .head
      case .byTruncatingMiddle: return .middle
      case .byClipping: return .clip
      default: return nil
      }
    }

    /// SwiftUI run wireframes take ids above every view's, from the host's id and the run's display
    /// list key, within the 53 bits a JSON number holds exactly.
    private static let swiftUIRunIdBase: Int64 = 1 << 52

    /// The share of `rect`'s area that `other` covers.
    private static func overlap(of rect: CGRect, with other: CGRect) -> Double {
      let area = rect.width * rect.height
      guard area > 0 else { return 0 }
      let shared = rect.intersection(other)
      return shared.isNull ? 0 : Double(shared.width * shared.height / area)
    }

    /// A Liquid Glass backdrop's shapes: each SDF element under it, which several glass views merged
    /// into one backdrop each keep, or else the backdrop rounded as the nearest ancestor of its size
    /// rounds it, or as a system platter. `nil` when the layer is no glass; none for a bar's edge
    /// effect, glass with no shape of its own across the window's whole width at its top or bottom edge.
    private static func glassShapes(of layer: CALayer, frame: CGRect,
                                    window: CGRect) -> [(owner: CALayer, frame: CGRect, cornerRadius: Double)]? {
      guard NSStringFromClass(type(of: layer)) == "CABackdropLayer",
            layer.filters?.contains(where: { String(describing: $0).contains("glass") }) == true else { return nil }
      var elements: [CALayer] = []
      var pending = layer.sublayers ?? []
      for _ in 0 ..< 16 where !pending.isEmpty {
        let next = pending.removeFirst()
        if next.cornerRadius > 0 { elements.append(next) }
        pending.append(contentsOf: next.sublayers ?? [])
      }
      if elements.count > 1 {
        return elements.map { element in
          let box = layer.convert(element.bounds, from: element)
          return (element, box.offsetBy(dx: frame.minX - layer.bounds.minX, dy: frame.minY - layer.bounds.minY), Double(element.cornerRadius))
        }
      }
      if let element = elements.first { return [(layer, frame, Double(element.cornerRadius))] }
      let rounded = backdropCornerRadius(of: layer)
      if rounded == 0, isWindowEdgeBar(frame, in: window) { return [] }
      return [(layer, frame, rounded > 0 ? rounded : min(Double(min(frame.width, frame.height) / 2), Self.platterCornerRadius))]
    }

    private static func isWindowEdgeBar(_ frame: CGRect, in window: CGRect) -> Bool {
      frame.minX <= window.minX + 1 && frame.maxX >= window.maxX - 1 && frame.height <= maximumEdgeBarHeight
        && (frame.minY <= window.minY + 1 || frame.maxY >= window.maxY - 1)
    }

    private static let maximumEdgeBarHeight: CGFloat = 120

    /// Whether the nearest view holding `layer` has the dark appearance.
    static func isDark(_ layer: CALayer) -> Bool {
      var current: CALayer? = layer
      for _ in 0 ..< 32 {
        guard let candidate = current else { return false }
        if let view = candidate.delegate as? UIView { return view.traitCollection.userInterfaceStyle == .dark }
        current = candidate.superlayer
      }
      return false
    }

    /// The font's CSS weight from its weight trait, `nil` when regular or when the font has none.
    static func weight(of font: UIFont) -> Int? {
      let css: Int
      if let known = fontWeights[font] {
        css = known
      } else {
        css = cssWeight(of: font)
        if fontWeights.count >= maximumCachedFontWeights { fontWeights.removeAll() }
        fontWeights[font] = css
      }
      return css == 400 ? nil : css
    }

    private static var fontWeights: [UIFont: Int] = [:]
    private static let maximumCachedFontWeights = 256
    private static let cssWeights: [(weight: UIFont.Weight, css: Int)] = [
      (.ultraLight, 100), (.thin, 200), (.light, 300), (.regular, 400), (.medium, 500), (.semibold, 600), (.bold, 700),
      (.heavy, 800), (.black, 900),
    ]

    private static func cssWeight(of font: UIFont) -> Int {
      guard let traits = font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any],
            let value = (traits[.weight] as? NSNumber)?.doubleValue else { return 400 }
      return cssWeights.min { abs(Double($0.weight.rawValue) - value) < abs(Double($1.weight.rawValue) - value) }!.css
    }

    /// The generic family of a font, from its stylistic class and traits. The font's name is read on
    /// the device only to recognise the system's rounded design, which has no trait of its own.
    static func family(of font: UIFont) -> ReplayText.Family? {
      let traits = font.fontDescriptor.symbolicTraits
      if traits.contains(.traitMonoSpace) { return .mono }
      let serifClasses: [UIFontDescriptor.SymbolicTraits] = [
        .classOldStyleSerifs, .classTransitionalSerifs, .classModernSerifs, .classClarendonSerifs,
        .classSlabSerifs, .classFreeformSerifs,
      ]
      let fontClass = traits.intersection(.classMask)
      if serifClasses.contains(fontClass) { return .serif }
      if font.fontName.range(of: "rounded", options: .caseInsensitive) != nil { return .rounded }
      return nil
    }

    private static func isSwiftUIImage(_ layer: CALayer) -> Bool {
      NSStringFromClass(type(of: layer)) == "SwiftUI.ImageLayer"
    }

    private static func isSwiftUIDrawing(_ layer: CALayer) -> Bool {
      NSStringFromClass(type(of: layer)).hasSuffix("CGDrawingLayer")
    }

    /// A system material's backdrop: the fill it reads as, from its own filters. A material maps the
    /// luminance under it through a curve, blends that in by an amount and adds a brightness; the
    /// straight line through the curve's ends makes that a flat colour laid over the content at an
    /// alpha, `amount × (1 − slope)`, which is what replay can draw. `nil` when the layer is no
    /// material backdrop, as for a legacy blur, whose tint is a subview with its own colour.
    static func materialFill(of layer: CALayer) -> ReplayColor? {
      guard NSStringFromClass(type(of: layer)).hasSuffix("BackdropLayer"), let filters = layer.filters, !filters.isEmpty else { return nil }
      var curve: [Double] = []
      var amount = 1.0
      var brightness = 0.0
      for case let filter as NSObject in filters {
        switch filter.value(forKey: "name") as? String {
        case "luminanceCurveMap":
          curve = (filter.value(forKey: "inputValues") as? [Any] ?? []).compactMap(Self.number)
          amount = filter.value(forKey: "inputAmount").flatMap(Self.number) ?? 1
        case "colorBrightness":
          brightness = filter.value(forKey: "inputAmount").flatMap(Self.number) ?? 0
        default:
          continue
        }
      }
      guard let low = curve.first, let high = curve.last, curve.count >= 2 else { return nil }
      let alpha = min(1, max(0, amount * (1 - (high - low))))
      guard alpha >= 0.01 else { return nil }
      let grey = UInt8((min(1, max(0, (amount * low + brightness) / alpha)) * 255).rounded())
      return ReplayColor(red: grey, green: grey, blue: grey, alpha: UInt8((alpha * 255).rounded()))
    }

    /// A vibrant material view's fill: its colour matrix, which recolours what is under it, applied to
    /// the colour the wireframes already captured under it make there, or to the system background
    /// of its appearance, light grey or near black, when they make none.
    func vibrantFill(of view: UIView, frame: CGRect) -> ReplayColor? {
      guard let matrix = Self.colorMatrix(of: view.layer) else { return nil }
      let fallback: Float = view.traitCollection.userInterfaceStyle == .dark ? 0.15 : 0.92
      let under = colorUnder(frame) ?? (fallback, fallback, fallback)
      return Self.apply(matrix, to: under, mask: Float(view.layer.backgroundColor?.alpha ?? 1))
    }

    /// The mean colour the opaque and translucent shapes already captured make at a 3 × 3 grid of points
    /// across `rect`, as sRGB components in 0...1, or `nil` when no opaque shape covers most of them,
    /// as over an image.
    func colorUnder(_ rect: CGRect, below limit: Int? = nil) -> (Float, Float, Float)? {
      let area = Self.rect(rect)
      let candidates = wireframes[..<min(limit ?? wireframes.count, wireframes.count)].reversed().prefix(Self.maximumBackdropScan)
        .map(\.wireframe).filter { area.isEmpty || !$0.visibleFrame.intersection(area).isEmpty }
      var samples: [(Float, Float, Float)] = []
      for fy in [1.0, 3.0, 5.0] {
        for fx in [1.0, 3.0, 5.0] {
          let point = Self.rect(CGRect(x: rect.minX + rect.width * fx / 6, y: rect.minY + rect.height * fy / 6, width: 0, height: 0))
          if let color = Self.composite(candidates, at: point) { samples.append(color) }
        }
      }
      guard samples.count >= 5 else { return nil }
      let n = Float(samples.count)
      return (samples.map(\.0).reduce(0, +) / n, samples.map(\.1).reduce(0, +) / n, samples.map(\.2).reduce(0, +) / n)
    }

    private static func composite(_ candidates: [Wireframe], at point: ReplayRect) -> (Float, Float, Float)? {
      var layers: [(color: ReplayColor, alpha: Float)] = []
      for wireframe in candidates {
        guard wireframe.visibleFrame.contains(point) else { continue }
        if wireframe.kind == .image || wireframe.kind == .placeholder || wireframe.kind == .keyboard { return nil }
        guard wireframe.kind == .shape, wireframe.path == nil, let color = wireframe.background, color.isVisible else { continue }
        let alpha = Float(color.alpha) / 255 * Float(wireframe.opacity)
        layers.append((color, alpha))
        if alpha >= 0.99 { break }
      }
      guard let base = layers.last, base.alpha >= 0.99 else { return nil }
      var mixed = (Float(base.color.red) / 255, Float(base.color.green) / 255, Float(base.color.blue) / 255)
      for layer in layers.dropLast().reversed() {
        let a = layer.alpha
        mixed = (a * Float(layer.color.red) / 255 + (1 - a) * mixed.0, a * Float(layer.color.green) / 255 + (1 - a) * mixed.1,
                 a * Float(layer.color.blue) / 255 + (1 - a) * mixed.2)
      }
      return mixed
    }

    private static let maximumBackdropScan = 4000

    /// A layer's `vibrantColorMatrix`, row-major 4 × 5, when it has one.
    private static func colorMatrix(of layer: CALayer) -> [Float]? {
      guard let filter = layer.filters?.lazy.compactMap({ $0 as? NSObject })
        .first(where: { $0.value(forKey: "name") as? String == "vibrantColorMatrix" }),
        let value = filter.value(forKey: "inputColorMatrix") as? NSValue else { return nil }
      var size = 0
      NSGetSizeAndAlignment(value.objCType, &size, nil)
      guard size == 20 * MemoryLayout<Float>.size else { return nil }
      var matrix = [Float](repeating: 0, count: 20)
      matrix.withUnsafeMutableBytes { value.getValue($0.baseAddress!, size: size) }
      return matrix
    }

    private static func apply(_ m: [Float], to under: (Float, Float, Float), mask: Float) -> ReplayColor {
      func channel(_ row: Int) -> Float {
        min(1, max(0, m[row * 5] * under.0 + m[row * 5 + 1] * under.1 + m[row * 5 + 2] * under.2 + m[row * 5 + 3] + m[row * 5 + 4]))
      }
      func byte(_ value: Float) -> UInt8 { UInt8((value * 255).rounded()) }
      return ReplayColor(red: byte(channel(0)), green: byte(channel(1)), blue: byte(channel(2)), alpha: byte(channel(3) * mask))
    }

    private static func number(_ value: Any) -> Double? {
      if let number = value as? NSNumber { return number.doubleValue }
      return Double("\(value)")
    }

    /// A backdrop's corner radius, or that of the nearest ancestor of its size that rounds it.
    private static func backdropCornerRadius(of layer: CALayer) -> Double {
      var current: CALayer? = layer
      for _ in 0 ..< 5 {
        guard let candidate = current, candidate.bounds.size == layer.bounds.size else { break }
        if candidate.cornerRadius > 0 { return Double(candidate.cornerRadius) }
        current = candidate.superlayer
      }
      return 0
    }

    /// Whether a layer composites over what is under it as a plain layer does.
    private static func compositesNormally(_ layer: CALayer) -> Bool {
      guard let filter = layer.compositingFilter else { return true }
      let name = (filter as? String) ?? ((filter as? NSObject)?.value(forKey: "name") as? String)
      return name == "sourceOver" || name == "normalBlendMode"
    }

    /// The corner radius of the system's glass platters, alerts' and popovers', for glass whose
    /// shape is drawn from an image rather than a radius: a capsule when it is smaller than that.
    private static let platterCornerRadius = 34.0

    /// The layer whose content a portal beside a glass backdrop shows on the glass: content walked
    /// before the glass, which Core Animation draws again above it.
    private static func portalSource(beside backdrop: CALayer) -> CALayer? {
      for sibling in backdrop.superlayer?.sublayers ?? [] where NSStringFromClass(type(of: sibling)).hasSuffix("PortalLayer") {
        if let source = (sibling as NSObject).value(forKey: "sourceLayer") as? CALayer { return source }
      }
      return nil
    }

    /// Moves the wireframe at `index` down to `target`, under the ones captured since, keeping the
    /// captured images on their wireframes.
    /// Moves each wireframe at `index` to just before the wireframe now at `before`, keeping the order of
    /// wireframes placed before the same one, and every index-keyed record with its wireframe.
    private func placeWireframes(_ placements: [(index: Int, before: Int)]) {
      guard !placements.isEmpty else { return }
      let moved = Set(placements.map(\.index))
      var placed: [Int: [Int]] = [:]
      for placement in placements { placed[placement.before, default: []].append(placement.index) }
      var order: [Int] = []
      order.reserveCapacity(wireframes.count)
      for index in wireframes.indices where !moved.contains(index) {
        order += placed.removeValue(forKey: index) ?? []
        order.append(index)
      }
      order += placed.keys.sorted().flatMap { placed[$0]! }
      var position = [Int](repeating: 0, count: wireframes.count)
      for (new, old) in order.enumerated() { position[old] = new }
      wireframes = order.map { wireframes[$0] }
      images = Dictionary(uniqueKeysWithValues: images.map { (position[$0.key], $0.value) })
      animatedSources = Dictionary(uniqueKeysWithValues: animatedSources.map { (position[$0.key], $0.value) })
      visited = visited.mapValues { $0 < position.count ? position[$0] : $0 }
    }

    private func moveWireframe(at index: Int, to target: Int) {
      guard target < index else { return }
      wireframes.insert(wireframes.remove(at: index), at: target)
      guard !images.isEmpty else { return }
      images = Dictionary(uniqueKeysWithValues: images.map { key, image in
        (key == index ? target : (key >= target && key < index ? key + 1 : key), image)
      })
    }

    /// Liquid Glass: what is under it, lightened toward white the more the lighter it is, as glass
    /// frosts light content and barely veils dark. The share, `0.2 + 0.5 × luminance` in the light
    /// appearance and `0.08 + 0.5 × luminance` in the dark, is fitted to recordings of glass over grey,
    /// colour and black; glass has no colour of its own to read. Over an image, where what is under it is
    /// unknown, a white veil at the share for mid luminance.
    func glassFill(over frame: CGRect, below limit: Int, dark: Bool) -> ReplayColor {
      let base: Float = dark ? 0.08 : 0.2
      guard let under = colorUnder(frame, below: limit) else {
        return ReplayColor(red: 255, green: 255, blue: 255, alpha: UInt8(((base + 0.2) * 255).rounded()))
      }
      let share = base + 0.5 * (0.2126 * under.0 + 0.7152 * under.1 + 0.0722 * under.2)
      func byte(_ value: Float) -> UInt8 { UInt8(((value + share * (1 - value)) * 255).rounded()) }
      return ReplayColor(red: byte(under.0), green: byte(under.1), blue: byte(under.2))
    }

    /// Views that draw a material: a sheet's card, a blur, or a floating bar's platter. They draw
    /// through layer filters whose colours mean nothing alone, so replay paints a light material.
    private static func materialCornerRadius(of view: UIView, frame: CGRect) -> Double? {
      let name = NSStringFromClass(type(of: view))
      if name.hasSuffix("_UIVisualEffectBackgroundView") { return Double(max(view.layer.cornerRadius, view.superview?.layer.cornerRadius ?? 0)) }
      if name.hasSuffix("PlatterView") { return Double(frame.height / 2) }
      return nil
    }

    private static func isSwiftUIHost(_ view: UIView) -> Bool {
      NSStringFromClass(type(of: view)).contains("Hosting")
    }

    /// How a player fits an image into its frame: `fill` crops, `fit` letterboxes, none stretches.
    private static func contentModeLabel(_ mode: UIView.ContentMode) -> String? {
      switch mode {
      case .scaleAspectFill: return "fill"
      case .scaleAspectFit, .center: return "fit"
      default: return nil
      }
    }

    // MARK: - Embedded content

    /// Identifiers of embedded wireframes: `embeddedIdBase | hostId << 32 | key`, clear of view
    /// identifiers and of SwiftUI runs' `1 << 52` base.
    private static let embeddedIdBase: Int64 = 1 << 51

    /// Draws another renderer's wireframes for `view`, moved from the view's coordinates to the
    /// screen, inside the walk's clip and opacity, under the privacy scope of the view.
    private func drawEmbedded(_ content: ReplayEmbeddedContent, in view: UIView, frame: CGRect, clip: CGRect, opacity: Double) {
      let hostId = identifier(of: view) & 0x7_FFFF
      if let screen = content.screen { embeddedScreens[ObjectIdentifier(view)] = screen }
      let scope = privacyScopes.last
      let walkClip = Self.rect(clip)
      for (index, item) in content.wireframes.enumerated() {
        var wireframe = item.wireframe
        wireframe.id = Self.embeddedIdBase | hostId << 32 | (wireframe.id & 0xFFFF_FFFF)
        wireframe.frame.x += Double(frame.minX)
        wireframe.frame.y += Double(frame.minY)
        if var inner = wireframe.clip {
          inner.x += Double(frame.minX)
          inner.y += Double(frame.minY)
          wireframe.clip = inner.intersection(walkClip)
        } else {
          wireframe.clip = walkClip
        }
        wireframe.opacity = ((wireframe.opacity * opacity) * 100).rounded() / 100
        let drawn = CGRect(x: wireframe.frame.x, y: wireframe.frame.y, width: wireframe.frame.width, height: wireframe.frame.height)
        guard !wireframe.frame.isEmpty, Self.isDrawable(drawn), !(wireframe.clip?.isEmpty ?? false) else { continue }
        let role = wireframe.text == nil ? item.textRole : max(item.textRole, scope?.minimumRole ?? .none)
        wireframes.append(CapturedWireframe(wireframe, textRole: role,
                                            privacyOverride: Self.stricter(item.privacyOverride, scope?.override)))
        if config.privacy.images == .content, wireframe.kind == .image, let image = content.images[index] {
          images[wireframes.count - 1] = image
        }
      }
    }

    /// Embedded content may tighten its host's privacy scope but never loosen it.
    private static func stricter(_ item: ReplayPrivacyOverride?, _ scope: ReplayPrivacyOverride?) -> ReplayPrivacyOverride? {
      func strictness(_ override: ReplayPrivacyOverride?) -> Int {
        switch override {
        case nil: 0
        case .unmask: 1
        case .mask: 2
        case .hide: 3
        }
      }
      return strictness(item) >= strictness(scope) ? item : scope
    }

    // MARK: - Wireframes

    private func appendText(_ value: String, role: CapturedWireframe.TextRole, for view: UIView, frame: CGRect, clip: CGRect,
                            opacity: Double, background: ReplayColor? = nil, color: UIColor?, font: UIFont,
                            alignment: NSTextAlignment, top: Bool,
                            lines: Int = 1, minimumScaleFactor: Double? = nil, truncation: ReplayText.Truncation? = nil) {
      let resolved = color?.resolvedColor(with: view.traitCollection)
      let text = ReplayText(value: value, color: resolved.flatMap { Self.color($0.cgColor) }, fontSize: Double(font.pointSize),
                            isBold: font.fontDescriptor.symbolicTraits.contains(.traitBold), weight: Self.weight(of: font),
                            alignment: Self.alignment(alignment, in: view), isTopAligned: top, maximumLines: lines,
                            family: Self.family(of: font), minimumScaleFactor: minimumScaleFactor, truncation: truncation)
      append(.text, for: view, slot: 1, frame: frame, clip: clip, opacity: opacity, background: background, text: text, role: role)
    }

    /// The fill a label paints into its own contents from `backgroundColor`; its layer's own background
    /// is checked by the caller. Resolved once per colour and appearance.
    private func labelFill(_ label: UILabel) -> ReplayColor? {
      guard let color = label.backgroundColor else { return nil }
      let key = ObjectIdentifier(label)
      let style = label.traitCollection.userInterfaceStyle
      if let cached = labelFills[key], cached.color === color, cached.style == style { return cached.fill }
      let fill = Self.color(color.resolvedColor(with: label.traitCollection).cgColor).flatMap { $0.isVisible ? $0 : nil }
      labelFills[key] = CachedLabelFill(color: color, style: style, fill: fill)
      return fill
    }

    @discardableResult
    private func append(_ kind: Wireframe.Kind, for owner: AnyObject, slot: Int64, frame: CGRect, clip: CGRect, opacity: Double,
                        background: ReplayColor? = nil, borderColor: ReplayColor? = nil, borderWidth: Double = 0,
                        cornerRadius: Double = 0, text: ReplayText? = nil, label: String? = nil,
                        role: CapturedWireframe.TextRole = .none, gradient: ReplayGradient? = nil, path: ReplayPath? = nil,
                        map: ReplayMap? = nil) -> Int? {
      append(kind, id: identifier(of: owner) * 8 + slot, frame: frame, clip: clip, opacity: opacity, background: background,
             borderColor: borderColor, borderWidth: borderWidth, cornerRadius: cornerRadius, text: text, label: label, role: role,
             gradient: gradient, path: path, map: map)
    }

    @discardableResult
    private func append(_ kind: Wireframe.Kind, id: Int64, frame: CGRect, clip: CGRect, opacity: Double,
                        background: ReplayColor? = nil, borderColor: ReplayColor? = nil, borderWidth: Double = 0,
                        cornerRadius: Double = 0, text: ReplayText? = nil, label: String? = nil,
                        role: CapturedWireframe.TextRole = .none, gradient: ReplayGradient? = nil, path: ReplayPath? = nil,
                        map: ReplayMap? = nil, video: ReplayVideo? = nil) -> Int? {
      guard frame.width > 0, frame.height > 0, Self.isDrawable(frame) else { return nil }
      let wireframe = Wireframe(id: id, kind: kind, frame: Self.rect(frame),
                                clip: Self.rect(clip), background: background, borderColor: borderColor,
                                borderWidth: borderWidth, cornerRadius: cornerRadius,
                                opacity: (opacity * 100).rounded() / 100, text: text, label: label, gradient: gradient, path: path,
                                map: map, video: video)
      let scope = privacyScopes.last
      let textRole = text == nil && path == nil ? role : max(role, scope?.minimumRole ?? .none)
      wireframes.append(CapturedWireframe(wireframe, textRole: textRole, privacyOverride: scope?.override))
      return wireframes.count - 1
    }

    private nonisolated(unsafe) static var identifierKey: UInt8 = 0
    private nonisolated(unsafe) static var lineIdentifiersKey: UInt8 = 0

    /// Stable ids for the lines of the text a view draws: its own text slot for the first line, and
    /// ids kept on the view for the rest.
    private func lineIdentifiers(of view: UIView, count: Int) -> [Int64] {
      var ids = [identifier(of: view) * 8 + 1]
      guard count > 1 else { return ids }
      let kept = (objc_getAssociatedObject(view, &Self.lineIdentifiersKey) as? NSMutableArray) ?? NSMutableArray()
      while kept.count < count - 1 {
        nextId += 1
        kept.add(NSNumber(value: nextId * 8 + 1))
      }
      objc_setAssociatedObject(view, &Self.lineIdentifiersKey, kept, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      ids += (0 ..< count - 1).map { (kept[$0] as! NSNumber).int64Value }
      return ids
    }

    private func identifier(of owner: AnyObject) -> Int64 {
      if let number = objc_getAssociatedObject(owner, &Self.identifierKey) as? NSNumber { return number.int64Value }
      nextId += 1
      objc_setAssociatedObject(owner, &Self.identifierKey, NSNumber(value: nextId), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      return nextId
    }

    // MARK: - Conversions

    /// Core Animation draws nothing for a layer as large as `CGRect.infinite`, and its edges are
    /// numbers no player can lay out.
    private static let maximumDrawableExtent: CGFloat = 1e7

    private static func isDrawable(_ frame: CGRect) -> Bool {
      [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy { $0.isFinite && abs($0) < maximumDrawableExtent }
    }

    static func rect(_ rect: CGRect) -> ReplayRect {
      ReplayRect(x: Double(rect.minX), y: Double(rect.minY), width: Double(rect.width), height: Double(rect.height))
    }

    static func color(_ cgColor: CGColor) -> ReplayColor? {
      guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
            let converted = cgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
            let components = converted.components, components.count >= 3 else { return nil }
      return ReplayColor(normalizedRed: Double(components[0]), green: Double(components[1]), blue: Double(components[2]),
                         alpha: Double(components.count > 3 ? components[3] : converted.alpha))
    }

    private static func alignment(_ alignment: NSTextAlignment, in view: UIView) -> ReplayText.Alignment {
      switch alignment {
      case .center: return .center
      case .right: return .right
      case .natural, .justified:
        return view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
      default: return .left
      }
    }

    static func foregroundScene() -> UIWindowScene? {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first { $0.activationState == .foregroundInactive }
    }

    /// The type name of the view controller on top: presented, then the selected tab, then the top of
    /// a navigation stack.
    static func screenName(of root: UIViewController?) -> String? {
      topController(of: root).map { String(describing: type(of: $0)) }
    }

    static func topController(of root: UIViewController?) -> UIViewController? {
      var current = root
      var depth = 0
      while let controller = current, depth < 32 {
        depth += 1
        if let presented = controller.presentedViewController, !presented.isBeingDismissed {
          current = presented
        } else if let tabs = controller as? UITabBarController, let selected = tabs.selectedViewController {
          current = selected
        } else if let navigation = controller as? UINavigationController, let top = navigation.topViewController {
          current = top
        } else {
          break
        }
      }
      return current
    }
  }
  final class Weak<Object: AnyObject> {
    weak var value: Object?
    init(_ value: Object) { self.value = value }
  }
#endif
