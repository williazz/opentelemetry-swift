/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  import UIKit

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
    private var visited = Set<ObjectIdentifier>()
    /// Frames of SwiftUI text read from enclosing hosts' display lists, so the bitmap layers that
    /// draw the same text don't also become text bars.
    private var swiftUITextFrames: [CGRect] = []
    /// Frames and opacities of the layers SwiftUI draws text and images into, under the hosts
    /// being walked. A run takes its opacity from the layer that draws it, since a transition can
    /// fade that layer through Core Animation without the display list saying so.
    private var swiftUIRunLayers: [SwiftUIRunLayer] = []

    struct SwiftUIRunLayer {
      let frame: CGRect
      let opacity: Double
      let drawsImage: Bool
    }
    /// Seconds left in this walk for reading SwiftUI text; a read that runs out resumes next walk.
    private var swiftUITextBudget: TimeInterval = 0
    private static let swiftUITextBudgetPerWalk: TimeInterval = 0.006
    /// The privacy in force at each level of the walk: the nearest view override, and the least
    /// role text gets inside a text input, so a field's own labels can't reveal what it holds.
    private var privacyScopes: [(override: ReplayPrivacyOverride?, minimumRole: CapturedWireframe.TextRole)] = []
    /// The secure or sensitive text input being edited, while touches are dropped.
    private weak var sensitiveEditor: UIView?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []
    private static let maximumDepth = 128
    /// Animations and scroll views found in this walk, and the ones enclosing the current layer.
    private var groups: [CapturedGroup] = []
    private var groupStack: [Int] = []
    /// Scroll views found in the last walk, sampled at display rate while they move.
    private var scrollViews: [(id: Int64, view: Weak<UIScrollView>)] = []
    private var lastOffsets: [Int64: CGPoint] = [:]
    private var scrollSamples: [ReplayScrollSample] = []
    private var displayLink: CADisplayLink?
    private var stillTicks = 0
    private static let maximumScrollSamples = 600
    private static let stillTicksBeforeStop = 6
    private var changeMonitor: ReplayChangeMonitor?
    private lazy var touchObserver = ReplayTouchObserver(onTouches: touches, onClick: clicks) { [weak self] view in
      self?.suppressesTouch(on: view) ?? false
    }
    /// Called on the first layer change after each walk, when `walksOnChange` is on.
    var onChange: (@MainActor () -> Void)?

    /// The views enclosing the layer being walked, so a surface without its own view can be
    /// snapshotted through the nearest one.
    private var viewStack: [UIView] = []
    /// The frames of the map views enclosing the layer being walked. Their tile layers, and their
    /// own views that fill them, are skipped, so only annotations and controls draw over the map.
    private var mapFrames: [CGRect] = []
    private var screenScale: CGFloat = 1
    /// Surface snapshots by wireframe index, encoded at their own size.
    private var surfaceImages: [Int: UIImage] = [:]
    /// Snapshots due this walk by wireframe index, taken after the walk unless covered.
    private var dueSnapshots: [Int: SnapshotRequest] = [:]
    /// The last snapshot of each surface by wireframe id, with the screen and content it was taken
    /// on, and the ones taken or kept this walk.
    private var lastSnapshots: [Int64: SurfaceSnapshot] = [:]
    private var keptSnapshots: [Int64: SurfaceSnapshot] = [:]
    /// When each surface on screen was first walked or last changed, and this walk's.
    private var surfacesSeen: [Int64: TimeInterval] = [:]
    private var keptSurfacesSeen: [Int64: TimeInterval] = [:]
    /// What each surface on screen showed at the last walk, with a count of its changes, and this
    /// walk's.
    private var surfaceContents: [Int64: (content: ReplaySurfaceContent?, changes: Int)] = [:]
    private var keptSurfaceContents: [Int64: (content: ReplaySurfaceContent?, changes: Int)] = [:]

    struct SurfaceSnapshot {
      let time: TimeInterval
      let image: UIImage
      let screen: Int
      let content: Int
    }

    struct SnapshotRequest {
      let id: Int64
      let host: UIView
      let rect: CGRect
      let content: Int
      /// The last snapshot, shown when a new one can't be taken.
      let fallback: UIImage?
    }
    /// The key window's screen name, a count of its changes, and when it last changed.
    private var currentScreen: String?
    private var screenChanges = 0
    private var screenChangedAt: TimeInterval = 0
    /// How long a surface stays on screen, or on screen after a screen change, before it is
    /// snapshotted, so the snapshot shows its first frames rather than the blank before them.
    private static let surfaceSettleInterval: TimeInterval = 1
    /// The share of a surface's visible area that opaque wireframes above it must cover for its
    /// snapshot to be dropped.
    private static let surfaceCoverShare = 0.5
    /// The playback each video was last sent with, and this walk's.
    private var lastVideos: [Int64: ReplayVideo] = [:]
    private var keptVideos: [Int64: ReplayVideo] = [:]
    /// How far a video's time may stray from where its last record's time and rate put it before
    /// it is sent again.
    private static let videoDriftMilliseconds: Double = 250

    init(config: SessionReplayConfig, touches: @escaping @MainActor ([ReplayTouch]) -> Void,
         clicks: @escaping @MainActor (ReplayClick) -> Void) {
      self.config = config
      self.touches = touches
      self.clicks = clicks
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
      if config.walksOnChange || config.samplesScrolling {
        changeMonitor = ReplayChangeMonitor { [weak self] in self?.layersChanged() }
      }
    }

    private func layersChanged() {
      if config.walksOnChange { onChange?() }
      startScrollSampling()
    }

    // MARK: - Scroll sampling

    private func startScrollSampling() {
      guard config.samplesScrolling, displayLink == nil, !scrollViews.isEmpty else { return }
      stillTicks = 0
      let link = CADisplayLink(target: DisplayLinkTarget { [weak self] in self?.sampleScrolls() ?? false },
                               selector: #selector(DisplayLinkTarget.tick(_:)))
      link.add(to: .main, forMode: .common)
      displayLink = link
    }

    /// Samples the offsets of scroll views that moved since the last tick; returns whether to keep
    /// sampling.
    private func sampleScrolls() -> Bool {
      let now = Date()
      var moved = false
      for (id, reference) in scrollViews {
        guard let view = reference.value, view.window != nil else { continue }
        let offset = view.contentOffset
        guard offset != lastOffsets[id] else { continue }
        lastOffsets[id] = offset
        moved = true
        if scrollSamples.count < Self.maximumScrollSamples {
          scrollSamples.append(ReplayScrollSample(containerId: id, timestamp: now, x: Double(offset.x), y: Double(offset.y)))
        }
      }
      stillTicks = moved ? 0 : stillTicks + 1
      guard stillTicks > Self.stillTicksBeforeStop else { return true }
      displayLink = nil
      return false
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
      changeMonitor?.reset()
      wireframes.removeAll(keepingCapacity: true)
      groups.removeAll(keepingCapacity: true)
      groupStack.removeAll(keepingCapacity: true)
      scrollViews.removeAll(keepingCapacity: true)
      privacyScopes.removeAll(keepingCapacity: true)
      images.removeAll(keepingCapacity: true)
      visited.removeAll(keepingCapacity: true)
      swiftUITextBudget = Self.swiftUITextBudgetPerWalk
      swiftUIRunLayers.removeAll(keepingCapacity: true)
      surfaceImages.removeAll(keepingCapacity: true)
      dueSnapshots.removeAll(keepingCapacity: true)
      viewStack.removeAll(keepingCapacity: true)
      mapFrames.removeAll(keepingCapacity: true)
      screenScale = CGFloat(scale)
      let keyWindow = windows.last(where: \.isKeyWindow) ?? windows.last
      let screen = keyWindow.flatMap { Self.screenName(of: $0.rootViewController) }
      if screen != currentScreen {
        currentScreen = screen
        screenChanges += 1
        screenChangedAt = ProcessInfo.processInfo.systemUptime
      }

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
      finishSurfaceSnapshots()

      let viewport = ReplayViewport(width: Double(bounds.width), height: Double(bounds.height), scale: scale)
      var capture = ReplayCapture(viewport: viewport, screen: screen,
                                  wireframes: wireframes, groups: groups, scrollSamples: scrollSamples)
      scrollSamples.removeAll(keepingCapacity: true)
      lastSnapshots = keptSnapshots
      keptSnapshots.removeAll(keepingCapacity: true)
      surfacesSeen = keptSurfacesSeen
      keptSurfacesSeen.removeAll(keepingCapacity: true)
      surfaceContents = keptSurfaceContents
      keptSurfaceContents.removeAll(keepingCapacity: true)
      lastVideos = keptVideos
      keptVideos.removeAll(keepingCapacity: true)
      if config.privacy.images == .content, !images.isEmpty || !surfaceImages.isEmpty {
        let images = images
        let surfaceImages = surfaceImages
        let maximumDimension = config.maximumImageDimension
        let maximumSurfaceDimension = config.maximumSurfaceDimension
        capture.finish = { wireframes in
          ReplayImageEncoder.resources(for: images, in: &wireframes, maximumDimension: maximumDimension) +
            ReplayImageEncoder.resources(for: surfaceImages, in: &wireframes, maximumDimension: maximumSurfaceDimension)
        }
      }
      return capture
    }

    // MARK: - Walking

    private func walk(layer modelLayer: CALayer, root: CALayer, origin: CGPoint, clip: CGRect, opacity: Double, depth: Int) {
      guard depth < Self.maximumDepth, !modelLayer.isHidden, modelLayer.opacity > 0.01,
            visited.insert(ObjectIdentifier(modelLayer)).inserted else { return }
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
      let visible = frame.intersection(clip)

      var pushedGroups = 0
      defer { groupStack.removeLast(pushedGroups) }
      var ownGroup: Int?
      if config.capturesAnimations, modelLayer.animationKeys()?.isEmpty == false {
        let animations = ReplayAnimationReader.animations(on: modelLayer, anchor: CGPoint(x: frame.midX, y: frame.midY))
        let subtree = animations.filter(\.movesSubtree)
        let own = animations.filter { !$0.movesSubtree }
        if !subtree.isEmpty {
          groups.append(CapturedGroup(animations: subtree))
          groupStack.append(groups.count - 1)
          pushedGroups += 1
        }
        if !own.isEmpty {
          groups.append(CapturedGroup(animations: own))
          ownGroup = groups.count - 1
          groupStack.append(groups.count - 1)
          pushedGroups += 1
        }
      }

      var entersMap = false
      defer { if entersMap { mapFrames.removeLast() } }
      if !visible.isNull, !visible.isEmpty {
        if let view, view.sessionReplayPrivacy == .hide {
          append(.placeholder, for: view, slot: 3, frame: frame, clip: clip, opacity: opacity,
                 background: ReplayColor(red: 230, green: 230, blue: 230), label: "hidden")
          return
        }
        if let surface = ReplaySurfaces.surface(of: modelLayer, view: view) {
          if !mapFrames.isEmpty, case .gpu = surface { return }
          drawSurface(surface, layer: modelLayer, view: view, frame: frame, clip: clip, opacity: opacity)
          guard surface == .map else { return }
          mapFrames.append(frame)
          entersMap = true
        } else if let map = mapFrames.last, Self.overlap(of: map, with: frame) > 0.9 {
          // A map's own backdrop, which would cover the map drawn under it.
        } else if let view, let radius = Self.materialCornerRadius(of: view, frame: frame) {
          append(.shape, for: view, slot: 0, frame: frame, clip: clip, opacity: opacity,
                 background: ReplayColor(red: 250, green: 250, blue: 252, alpha: 235), cornerRadius: radius)
        } else if let radius = Self.glassCornerRadius(of: modelLayer, frame: frame) {
          append(.shape, for: modelLayer, slot: 0, frame: frame, clip: clip, opacity: opacity,
                 background: ReplayColor(red: 200, green: 200, blue: 205, alpha: 60), cornerRadius: radius)
        } else {
          drawShape(of: layer, owner: view ?? modelLayer, frame: frame, clip: clip, opacity: opacity)
        }
        if let view {
          if !Self.drawsTextAboveSubviews(view) { drawContent(of: view, frame: frame, clip: clip, opacity: opacity) }
        } else {
          if Self.isSwiftUIImage(layer) {
            swiftUIRunLayers.append(SwiftUIRunLayer(frame: frame, opacity: opacity, drawsImage: true))
          } else if Self.isSwiftUIDrawing(layer) {
            swiftUIRunLayers.append(SwiftUIRunLayer(frame: frame, opacity: opacity, drawsImage: false))
          }
          drawContent(of: layer, owner: modelLayer, frame: frame, clip: clip, opacity: opacity)
        }
      } else if clipsChildren || view?.sessionReplayPrivacy == .hide {
        return
      }
      if ownGroup != nil {
        groupStack.removeLast()
        pushedGroups -= 1
      }
      defer {
        if let view, Self.drawsTextAboveSubviews(view), !visible.isNull, !visible.isEmpty {
          drawContent(of: view, frame: frame, clip: clip, opacity: opacity)
        }
      }

      guard let sublayers = modelLayer.sublayers, !sublayers.isEmpty else { return }
      let childClip = clipsChildren ? clip.intersection(frame) : clip
      if childClip.isNull || childClip.isEmpty { return }
      if config.samplesScrolling, let scrollView = view as? UIScrollView, !(scrollView is UITextView) {
        let id = identifier(of: scrollView)
        let offset = scrollView.contentOffset
        lastOffsets[id] = offset
        scrollViews.append((id: id, view: Weak(scrollView)))
        groups.append(CapturedGroup(scroll: ReplayScroll(containerId: id, x: Double(offset.x), y: Double(offset.y))))
        groupStack.append(groups.count - 1)
        pushedGroups += 1
      }
      let swiftUIRuns = view.flatMap { Self.isSwiftUIHost($0) ? SwiftUIDisplayList.runs(in: $0, budget: &swiftUITextBudget) : nil } ?? []
      let mark = swiftUITextFrames.count
      let layerMark = swiftUIRunLayers.count
      let swiftUITextInHost = view.map { host in swiftUIRuns.filter { $0.text != nil }.map { $0.frame(in: host) } } ?? []
      swiftUITextFrames.append(contentsOf: swiftUITextInHost.map { $0.offsetBy(dx: frame.minX, dy: frame.minY) })
      for sublayer in sublayers {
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

    // MARK: - Surfaces

    /// Draws a surface the view tree can't describe: a map with its camera, a video with its
    /// playback, a rate-limited snapshot when opted in, or a labelled placeholder.
    private func drawSurface(_ surface: ReplaySurface, layer: CALayer, view: UIView?, frame: CGRect, clip: CGRect, opacity: Double) {
      let owner: AnyObject = view ?? layer
      let id = identifier(of: owner) * 8 + 3
      let override = privacyScopes.last?.override
      let masked = override == .mask || override == .hide
      var map: ReplayMapCamera?
      var playback: ReplayVideo?
      if !masked {
        if surface == .map, config.privacy.maps == .camera, let view { map = ReplaySurfaces.mapCamera(of: view) }
        if surface == .video {
          playback = ReplaySurfaces.video(of: layer, frame: frame, includesURL: config.privacy.video == .source, now: Date())
        }
      }
      let video = playback.map { steadied($0, id: id) }
      var snapshot = SnapshotDecision.placeholder
      if map == nil, !masked, surface.snapshots, config.privacy.snapshotsSurfaces {
        snapshot = surfaceSnapshot(id: id, content: ReplaySurfaces.content(of: surface, layer: layer, view: view, video: playback),
                                   layer: layer, view: view)
      }
      let index = append(snapshot.isPlaceholder ? .placeholder : .image, id: id, frame: frame, clip: clip, opacity: opacity,
                         background: surfaceBackground(layer: layer, view: view), label: surface.label, map: map, video: video)
      guard let index else { return }
      switch snapshot {
      case .placeholder: break
      case let .reuse(image): surfaceImages[index] = image
      case let .take(request): dueSnapshots[index] = request
      }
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

    /// The surface's own opaque background, or its view's or nearest enclosing view's, which shows
    /// before the first frame and around a letterboxed picture.
    private func surfaceBackground(layer: CALayer, view: UIView?) -> ReplayColor? {
      let candidates = [layer.backgroundColor, view?.backgroundColor?.cgColor, viewStack.last(where: { $0 !== view })?.backgroundColor?.cgColor]
      for candidate in candidates {
        if let color = candidate.flatMap(Self.color), color.isVisible { return color }
      }
      return nil
    }

    enum SnapshotDecision {
      case placeholder
      case reuse(UIImage)
      case take(SnapshotRequest)

      var isPlaceholder: Bool {
        if case .placeholder = self { return true }
        return false
      }
    }

    /// Whether the surface shows a snapshot this walk. A surface whose `content` changed since the
    /// last walk shows none and settles again. One that has settled is snapshotted once per screen
    /// and content, never sooner than `surfaceSnapshotInterval` after the last; in between the last
    /// one is reused while its content holds, so it travels once.
    private func surfaceSnapshot(id: Int64, content: ReplaySurfaceContent?, layer: CALayer, view: UIView?) -> SnapshotDecision {
      let now = ProcessInfo.processInfo.systemUptime
      let previous = surfaceContents[id]
      let changed = previous.map { ReplaySurfaceContent.changed(from: $0.content, to: content) } ?? false
      let changes = (previous?.changes ?? 0) + (changed ? 1 : 0)
      keptSurfaceContents[id] = (content, changes)
      let seen = changed ? now : surfacesSeen[id] ?? now
      keptSurfacesSeen[id] = seen
      let last = lastSnapshots[id]
      if let last { keptSnapshots[id] = last }
      if changed { return .placeholder }
      let current = last.flatMap { $0.content == changes ? $0.image : nil }
      guard Self.snapshotIsDue(now: now, onScreenSince: max(seen, screenChangedAt), screen: screenChanges, content: changes,
                               last: last.map { (time: $0.time, screen: $0.screen, content: $0.content) },
                               interval: config.surfaceSnapshotInterval),
        let host = view ?? viewStack.last else {
        return current.map(SnapshotDecision.reuse) ?? .placeholder
      }
      let rect = view != nil ? host.bounds : layer.convert(layer.bounds, to: host.layer)
      return .take(SnapshotRequest(id: id, host: host, rect: rect, content: changes, fallback: current))
    }

    /// Drops the snapshots of surfaces that opaque wireframes above them mostly cover, restarting
    /// their settle clock, then takes the snapshots still due.
    private func finishSurfaceSnapshots() {
      guard !surfaceImages.isEmpty || !dueSnapshots.isEmpty else { return }
      let now = ProcessInfo.processInfo.systemUptime
      for index in Array(surfaceImages.keys) + Array(dueSnapshots.keys)
        where Self.coveredShare(of: index, in: wireframes) >= Self.surfaceCoverShare {
        surfaceImages[index] = nil
        dueSnapshots[index] = nil
        wireframes[index].wireframe.kind = .placeholder
        keptSurfacesSeen[wireframes[index].wireframe.id] = now
      }
      for (index, request) in dueSnapshots {
        let pixels = ReplaySurfaces.snapshotPixels(for: request.rect.size, capture: config.privacy.surfaces,
                                                   maximumDimension: config.maximumSurfaceDimension, screenScale: screenScale)
        if let image = ReplaySurfaces.snapshot(of: request.host, rect: request.rect, pixels: pixels) {
          surfaceImages[index] = image
          keptSnapshots[request.id] = SurfaceSnapshot(time: now, image: image, screen: screenChanges, content: request.content)
        } else if let fallback = request.fallback {
          surfaceImages[index] = fallback
        } else {
          wireframes[index].wireframe.kind = .placeholder
        }
      }
      dueSnapshots.removeAll(keepingCapacity: true)
    }

    /// Whether a surface on screen since `onScreenSince`, on the `screen`th screen and after its
    /// `content`th content change, is due a new snapshot: it has settled, and it has none from this
    /// screen and content nor one within `interval`.
    static func snapshotIsDue(now: TimeInterval, onScreenSince: TimeInterval, screen: Int, content: Int,
                              last: (time: TimeInterval, screen: Int, content: Int)?, interval: TimeInterval) -> Bool {
      if let last, (last.screen == screen && last.content == content) || now - last.time < interval { return false }
      return now - onScreenSince >= surfaceSettleInterval
    }

    /// The share of the visible area of the wireframe at `index` that opaque wireframes after it
    /// cover: those with an opaque background at full opacity, other than images, whose background
    /// is a tint. Overlaps are summed and capped at the whole, so overlapping covers count twice.
    static func coveredShare(of index: Int, in wireframes: [CapturedWireframe]) -> Double {
      let surface = wireframes[index].wireframe
      let visible = surface.frame.intersection(surface.clip ?? surface.frame)
      guard visible.area > 0 else { return 0 }
      var covered = 0.0
      for item in wireframes[(index + 1)...] {
        let cover = item.wireframe
        guard cover.kind != .image, cover.opacity >= 1, cover.background?.isOpaque == true else { continue }
        covered += visible.intersection(cover.frame.intersection(cover.clip ?? cover.frame)).area
        if covered >= visible.area { return 1 }
      }
      return covered / visible.area
    }

    private func drawShape(of layer: CALayer, owner: AnyObject, frame: CGRect, clip: CGRect, opacity: Double) {
      guard layer.compositingFilter == nil, layer.filters?.isEmpty ?? true else { return }
      let background = layer.backgroundColor.flatMap(Self.color)
      let borderWidth = Double(layer.borderWidth)
      let border = borderWidth > 0 ? layer.borderColor.flatMap(Self.color) : nil
      var fill = background?.isVisible == true ? background : nil
      if fill == nil, let shape = layer as? CAShapeLayer, let color = shape.fillColor.flatMap(Self.color), color.isVisible, shape.path != nil {
        fill = color
      }
      guard fill != nil || border?.isVisible == true else { return }
      append(.shape, for: owner, slot: 0, frame: frame, clip: clip, opacity: opacity, background: fill,
             borderColor: border, borderWidth: borderWidth, cornerRadius: Double(layer.cornerRadius))
    }

    private func drawContent(of view: UIView, frame: CGRect, clip: CGRect, opacity: Double) {
      switch view {
      case let label as UILabel:
        let value = label.attributedText?.string ?? label.text ?? ""
        guard !value.isEmpty, let font = label.font else { return }
        appendText(value, role: .display, for: view, frame: frame, clip: clip, opacity: opacity, color: label.textColor,
                   font: font, alignment: label.textAlignment, top: false, lines: label.numberOfLines)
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
        if config.privacy.images == .content, let index { images[index] = image.isSymbolImage ? image.withTintColor(imageView.tintColor) : image }
      case let effect as UIVisualEffectView where effect.effect != nil:
        append(.shape, for: view, slot: 1, frame: frame, clip: clip, opacity: opacity,
               background: ReplayColor(red: 242, green: 242, blue: 247, alpha: 200),
               cornerRadius: Double(max(effect.layer.cornerRadius, effect.contentView.layer.cornerRadius)))
      case let toggle as UISwitch:
        let on = toggle.isOn
        let track = on ? (toggle.onTintColor ?? .systemGreen) : .systemGray5
        append(.shape, for: view, slot: 1, frame: frame, clip: clip, opacity: opacity,
               background: Self.color(track.cgColor), cornerRadius: Double(frame.height / 2))
      default:
        return
      }
    }

    private func drawContent(of layer: CALayer, owner: CALayer, frame: CGRect, clip: CGRect, opacity: Double) {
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

    /// Text and image runs from a SwiftUI host's display list, painted above the host's layers.
    private func drawSwiftUIRuns(_ runs: [SwiftUIDisplayList.Run], of host: UIView, origin: CGPoint, clip: CGRect,
                                 opacity: Double, layers: ArraySlice<SwiftUIRunLayer>) {
      let hostDrawsImageLayers = layers.contains(where: \.drawsImage)
      let hostDrawsTextLayers = layers.contains { !$0.drawsImage }
      let hostId = identifier(of: host)
      var used = Set<Int64>()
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
      let attributes = run.attributes(at: 0, effectiveRange: nil)
      let font = (attributes[.font] as? UIFont) ?? .systemFont(ofSize: 17)
      let color = (attributes[.foregroundColor] as? UIColor).map { $0.resolvedColor(with: host.traitCollection).cgColor }
      let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle
      let wraps = frame.height > font.lineHeight * 1.5
      let base = color.flatMap(Self.color)
      var colorRuns: [ReplayText.ColorRun] = []
      run.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: run.length)) { value, range, _ in
        guard let runColor = (value as? UIColor).flatMap({ Self.color($0.resolvedColor(with: host.traitCollection).cgColor) }),
              runColor != base else { return }
        colorRuns.append(ReplayText.ColorRun(start: range.location, length: range.length, color: runColor))
      }
      let text = ReplayText(value: run.string, color: base, fontSize: Double(font.pointSize),
                            isBold: font.fontDescriptor.symbolicTraits.contains(.traitBold),
                            alignment: Self.alignment(paragraph?.alignment ?? .natural, in: host),
                            isTopAligned: wraps, maximumLines: wraps ? 0 : 1, family: Self.family(of: font),
                            colorRuns: colorRuns)
      append(.text, id: id, frame: frame, clip: clip, opacity: opacity, text: text, role: .display)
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

    /// A Liquid Glass backdrop: its shape's corner radius, from the SDF element layer under it.
    /// Glass draws through backdrop filters whose colours mean nothing alone, so replay paints a
    /// translucent grey that reads on light and dark content alike.
    private static func glassCornerRadius(of layer: CALayer, frame: CGRect) -> Double? {
      guard NSStringFromClass(type(of: layer)) == "CABackdropLayer",
            layer.filters?.contains(where: { String(describing: $0).contains("glass") }) == true else { return nil }
      var pending = layer.sublayers ?? []
      for _ in 0 ..< 16 where !pending.isEmpty {
        let next = pending.removeFirst()
        if next.cornerRadius > 0 { return Double(next.cornerRadius) }
        pending.append(contentsOf: next.sublayers ?? [])
      }
      return Double(min(frame.width, frame.height) / 2)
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

    // MARK: - Wireframes

    private func appendText(_ value: String, role: CapturedWireframe.TextRole, for view: UIView, frame: CGRect, clip: CGRect,
                            opacity: Double, color: UIColor?, font: UIFont, alignment: NSTextAlignment, top: Bool,
                            lines: Int = 1) {
      let resolved = color?.resolvedColor(with: view.traitCollection)
      let text = ReplayText(value: value, color: resolved.flatMap { Self.color($0.cgColor) }, fontSize: Double(font.pointSize),
                            isBold: font.fontDescriptor.symbolicTraits.contains(.traitBold),
                            alignment: Self.alignment(alignment, in: view), isTopAligned: top, maximumLines: lines,
                            family: Self.family(of: font))
      append(.text, for: view, slot: 1, frame: frame, clip: clip, opacity: opacity, text: text, role: role)
    }

    @discardableResult
    private func append(_ kind: Wireframe.Kind, for owner: AnyObject, slot: Int64, frame: CGRect, clip: CGRect, opacity: Double,
                        background: ReplayColor? = nil, borderColor: ReplayColor? = nil, borderWidth: Double = 0,
                        cornerRadius: Double = 0, text: ReplayText? = nil, label: String? = nil,
                        role: CapturedWireframe.TextRole = .none) -> Int? {
      append(kind, id: identifier(of: owner) * 8 + slot, frame: frame, clip: clip, opacity: opacity, background: background,
             borderColor: borderColor, borderWidth: borderWidth, cornerRadius: cornerRadius, text: text, label: label, role: role)
    }

    @discardableResult
    private func append(_ kind: Wireframe.Kind, id: Int64, frame: CGRect, clip: CGRect, opacity: Double,
                        background: ReplayColor? = nil, borderColor: ReplayColor? = nil, borderWidth: Double = 0,
                        cornerRadius: Double = 0, text: ReplayText? = nil, label: String? = nil,
                        map: ReplayMapCamera? = nil, video: ReplayVideo? = nil,
                        role: CapturedWireframe.TextRole = .none) -> Int? {
      guard frame.width > 0, frame.height > 0, Self.isDrawable(frame) else { return nil }
      let wireframe = Wireframe(id: id, kind: kind, frame: Self.rect(frame),
                                clip: Self.rect(clip), background: background, borderColor: borderColor,
                                borderWidth: borderWidth, cornerRadius: cornerRadius,
                                opacity: (opacity * 100).rounded() / 100, text: text, label: label, map: map, video: video)
      let scope = privacyScopes.last
      let textRole = text == nil ? role : max(role, scope?.minimumRole ?? .none)
      wireframes.append(CapturedWireframe(wireframe, textRole: textRole, privacyOverride: scope?.override, groups: groupStack))
      return wireframes.count - 1
    }

    private nonisolated(unsafe) static var identifierKey: UInt8 = 0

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
      return current.map { String(describing: type(of: $0)) }
    }
  }
  final class Weak<Object: AnyObject> {
    weak var value: Object?
    init(_ value: Object) { self.value = value }
  }

  /// Forwards display-link ticks without the link retaining the capture source.
  @MainActor
  private final class DisplayLinkTarget: NSObject {
    private let action: @MainActor () -> Bool
    init(_ action: @escaping @MainActor () -> Bool) { self.action = action }
    @objc func tick(_ link: CADisplayLink) {
      if !action() { link.invalidate() }
    }
  }
#endif
