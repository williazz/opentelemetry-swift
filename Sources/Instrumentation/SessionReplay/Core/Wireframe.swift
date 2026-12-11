/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// A rectangle in screen points, rounded to whole points on the wire.
public struct ReplayRect: Equatable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  public var isEmpty: Bool { width <= 0 || height <= 0 }
  public var maxX: Double { x + width }
  public var maxY: Double { y + height }
  public var area: Double { isEmpty ? 0 : width * height }

  public func intersection(_ other: ReplayRect) -> ReplayRect {
    let x0 = max(x, other.x), y0 = max(y, other.y)
    let x1 = min(maxX, other.maxX), y1 = min(maxY, other.maxY)
    guard x1 > x0, y1 > y0 else { return ReplayRect(x: x0, y: y0, width: 0, height: 0) }
    return ReplayRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
  }

  public func contains(_ other: ReplayRect) -> Bool {
    other.x >= x && other.y >= y && other.maxX <= maxX && other.maxY <= maxY
  }

  /// The rectangle as it travels: whole points, so sub-point animation jitter does not count as change.
  public var rounded: ReplayRect {
    let x0 = x.rounded(), y0 = y.rounded()
    return ReplayRect(x: x0, y: y0, width: (maxX).rounded() - x0, height: (maxY).rounded() - y0)
  }
}

/// An sRGB colour with alpha, each channel 0...255.
public struct ReplayColor: Equatable, Sendable {
  public var red: UInt8
  public var green: UInt8
  public var blue: UInt8
  public var alpha: UInt8

  public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  /// Builds a colour from 0...1 channels, clamping each.
  public init(normalizedRed red: Double, green: Double, blue: Double, alpha: Double) {
    func byte(_ value: Double) -> UInt8 { UInt8(max(0, min(255, (value * 255).rounded()))) }
    self.init(red: byte(red), green: byte(green), blue: byte(blue), alpha: byte(alpha))
  }

  public var isVisible: Bool { alpha > 2 }
  public var isOpaque: Bool { alpha == 255 }

  /// `RRGGBBAA`, or `RRGGBB` when opaque.
  public var hex: String {
    let rgb = String(format: "%02x%02x%02x", red, green, blue)
    return isOpaque ? rgb : rgb + String(format: "%02x", alpha)
  }
}

/// The text a wireframe draws, or how much text masking hid.
public struct ReplayText: Equatable, Sendable {
  public enum Alignment: String, Sendable {
    case left = "l", center = "c", right = "r"
  }

  /// The generic family of the app's font, so a player can draw serif or monospaced text as such.
  /// Only the generic family is recorded, never the font's name.
  public enum Family: String, Sendable {
    case serif, mono, rounded
  }

  /// A stretch of the text drawn in another colour than the text's own, such as a link.
  public struct ColorRun: Equatable, Sendable {
    /// The run's start and length in UTF-16 code units of `value`.
    public var start: Int
    public var length: Int
    public var color: ReplayColor

    public init(start: Int, length: Int, color: ReplayColor) {
      self.start = start
      self.length = length
      self.color = color
    }
  }

  /// The text itself, or `nil` when masked.
  public var value: String?
  /// The number of characters masking replaced; `0` when the text is shown.
  public var maskedLength: Int
  public var color: ReplayColor?
  public var fontSize: Double
  public var isBold: Bool
  /// The font's CSS weight, 100 to 900; `nil` when regular or unknown, where `isBold` alone applies.
  public var weight: Int?
  public var alignment: Alignment
  /// Whether the text starts at the top of the frame, as in a text view, instead of being centred.
  public var isTopAligned: Bool
  /// The most lines the text wraps to; `0` means no limit.
  public var maximumLines: Int
  /// The font's generic family; `nil` for the platform's default sans-serif.
  public var family: Family?
  /// Stretches drawn in another colour than `color`; empty when the text is one colour or masked.
  public var colorRuns: [ColorRun]
  /// How far the app may shrink the font to fit the frame, 0...1; `nil` when it never shrinks.
  public var minimumScaleFactor: Double?
  /// Where text that still overflows is cut; `nil` for the default, an ellipsis at the end.
  public var truncation: Truncation?

  public enum Truncation: String, Sendable {
    case head = "h", middle = "m", tail = "t", clip = "c"
  }

  /// Whether the frame is exactly the text's own width in the app's font, so a player can scale
  /// its font's line to that width and draw each glyph where the app did.
  public var fitsFrameWidth: Bool

  public init(value: String?, maskedLength: Int = 0, color: ReplayColor?, fontSize: Double,
              isBold: Bool = false, weight: Int? = nil, alignment: Alignment = .left, isTopAligned: Bool = false,
              maximumLines: Int = 1, family: Family? = nil, colorRuns: [ColorRun] = [], minimumScaleFactor: Double? = nil,
              truncation: Truncation? = nil, fitsFrameWidth: Bool = false) {
    self.value = value
    self.maskedLength = maskedLength
    self.color = color
    self.fontSize = fontSize
    self.isBold = isBold
    self.alignment = alignment
    self.isTopAligned = isTopAligned
    self.maximumLines = max(0, maximumLines)
    self.family = family
    self.colorRuns = colorRuns
    self.minimumScaleFactor = minimumScaleFactor.flatMap { $0 > 0 && $0 < 1 ? $0 : nil }
    self.truncation = truncation == .tail ? nil : truncation
    self.fitsFrameWidth = fitsFrameWidth
    self.weight = weight
  }
}

/// A gradient a shape fills its frame with, as `CAGradientLayer` draws it.
public struct ReplayGradient: Equatable, Sendable {
  public enum Kind: String, Sendable {
    case axial = "a", radial = "r", conic = "c"
  }

  /// The most colour stops sent; a gradient with more keeps evenly spaced ones.
  public static let maximumStops = 16

  public var kind: Kind
  public var colors: [ReplayColor]
  /// Each colour's position, 0...1, as many as `colors`.
  public var locations: [Double]
  /// Start and end points in unit coordinates of the frame.
  public var startX: Double
  public var startY: Double
  public var endX: Double
  public var endY: Double

  public init(kind: Kind = .axial, colors: [ReplayColor], locations: [Double]? = nil,
              startX: Double = 0.5, startY: Double = 0, endX: Double = 0.5, endY: Double = 1) {
    var colors = colors
    var locations = locations.flatMap { $0.count == colors.count ? $0 : nil }
      ?? colors.indices.map { colors.count > 1 ? Double($0) / Double(colors.count - 1) : 0 }
    if colors.count > Self.maximumStops {
      let picks = (0 ..< Self.maximumStops).map { $0 * (colors.count - 1) / (Self.maximumStops - 1) }
      colors = picks.map { colors[$0] }
      locations = picks.map { locations[$0] }
    }
    self.kind = kind
    self.colors = colors
    self.locations = locations.map { min(1, max(0, $0)) }
    self.startX = startX
    self.startY = startY
    self.endX = endX
    self.endY = endY
  }

  /// Whether every stop is opaque, so the gradient paints every pixel of its frame.
  public var isOpaque: Bool { !colors.isEmpty && colors.allSatisfy(\.isOpaque) }

  /// The stops' mean colour, which a player that can't draw gradients fills with instead.
  public var averageColor: ReplayColor? {
    guard !colors.isEmpty else { return nil }
    func mean(_ channel: (ReplayColor) -> UInt8) -> UInt8 {
      UInt8((Double(colors.reduce(0) { $0 + Int(channel($1)) }) / Double(colors.count)).rounded())
    }
    return ReplayColor(red: mean(\.red), green: mean(\.green), blue: mean(\.blue), alpha: mean(\.alpha))
  }
}

/// A path that clips a wireframe, as a shape layer set as an ancestor's `mask` clips it: SVG path
/// data in the grammar of `ReplayPath.d`, in points from `origin`, a point on the screen.
public struct ReplayClipPath: Equatable, Sendable {
  public var originX: Double
  public var originY: Double
  public var d: String
  public var evenOdd: Bool

  public init(originX: Double, originY: Double, d: String, evenOdd: Bool = false) {
    self.originX = originX
    self.originY = originY
    self.d = d
    self.evenOdd = evenOdd
  }
}

/// A path a shape draws instead of its rectangle, as `CAShapeLayer` draws it.
public struct ReplayPath: Equatable, Sendable {
  /// The most path elements sent; a longer path sends no `d`, and players draw the shape's rectangle.
  public static let maximumElements = 256

  /// SVG path data (`M`, `L`, `Q`, `C`, `Z`, absolute) in points from the frame's origin, each
  /// coordinate rounded to 0.5 pt; `nil` when privacy hides the path or it is too long.
  public var d: String?
  public var fill: ReplayColor?
  public var stroke: ReplayColor?
  public var lineWidth: Double
  public var dash: [Double]
  public var evenOdd: Bool

  public init(d: String?, fill: ReplayColor? = nil, stroke: ReplayColor? = nil, lineWidth: Double = 1,
              dash: [Double] = [], evenOdd: Bool = false) {
    self.d = d
    self.fill = fill
    self.stroke = stroke
    self.lineWidth = lineWidth
    self.dash = dash
    self.evenOdd = evenOdd
  }
}

/// Where a player can fetch an animated image's encoded source, to animate it in place of the captured frame.
public struct ReplayAsset: Equatable, Sendable {
  /// Lowercase hex SHA-256 of the encoded bytes, for a player that holds the app's assets by content.
  public var sha256: String?
  /// The http(s) URL the image was loaded from; never one carrying credentials.
  public var url: String?
  /// The encoded format, such as `image/gif`.
  public var mimeType: String?
  /// Epoch milliseconds at which a loop of the animation started, so a player can match its phase.
  public var loopStartMs: Int64?

  public init(sha256: String? = nil, url: String? = nil, mimeType: String? = nil, loopStartMs: Int64? = nil) {
    self.sha256 = sha256
    self.url = url
    self.mimeType = mimeType
    self.loopStartMs = loopStartMs
  }
}

/// What a map shows: its type, and where it looks when the camera was recorded.
public struct ReplayMap: Equatable, Sendable {
  public enum MapType: String, Sendable {
    case standard, satellite, hybrid, muted
  }

  public var mapType: MapType
  public var isDark: Bool
  public var camera: ReplayMapCamera?

  public init(mapType: MapType = .standard, isDark: Bool = false, camera: ReplayMapCamera? = nil) {
    self.mapType = mapType
    self.isDark = isDark
    self.camera = camera
  }
}

/// Where a map looks.
public struct ReplayMapCamera: Equatable, Sendable {
  public var latitude: Double
  public var longitude: Double
  /// The visible region's height and width in degrees.
  public var latitudeSpan: Double
  public var longitudeSpan: Double
  /// Degrees clockwise from north.
  public var heading: Double
  /// Degrees from looking straight down.
  public var pitch: Double

  public init(latitude: Double, longitude: Double, latitudeSpan: Double, longitudeSpan: Double, heading: Double = 0,
              pitch: Double = 0) {
    self.latitude = latitude
    self.longitude = longitude
    self.latitudeSpan = latitudeSpan
    self.longitudeSpan = longitudeSpan
    self.heading = heading
    self.pitch = pitch
  }
}

/// The playback of a video layer, so a player can show its state and progress, and play the same
/// media when its address was recorded.
public struct ReplayVideo: Equatable, Sendable {
  public enum State: String, Sendable {
    case playing = "play", paused = "pause", waiting = "wait"
  }

  public var state: State
  /// The media time at `anchor`, in milliseconds; `nil` before the media is ready.
  public var time: Int64?
  /// When `time` was read, in epoch milliseconds. A player adds `rate` × the time since then.
  public var anchor: Int64?
  /// The media's length in milliseconds; `nil` while unknown or live.
  public var duration: Int64?
  public var rate: Double
  /// Where the picture is drawn inside the layer's frame, in screen points.
  public var videoRect: ReplayRect?
  /// The media's address as scheme, host and path. Sent only with `ReplayPrivacy.video` set to `source`.
  public var url: String?

  public init(state: State, time: Int64? = nil, anchor: Int64? = nil, duration: Int64? = nil, rate: Double = 0,
              videoRect: ReplayRect? = nil, url: String? = nil) {
    self.state = state
    self.time = time
    self.anchor = anchor
    self.duration = duration
    self.rate = rate
    self.videoRect = videoRect
    self.url = url
  }
}

/// One drawable box of a replay frame. Frames are flat lists of wireframes in paint order,
/// each positioned in screen points, so a player needs no view tree to draw them.
public struct Wireframe: Equatable, Sendable {
  public enum Kind: String, Sendable {
    /// A filled or bordered rectangle.
    case shape = "s"
    /// Text, shown or masked.
    case text = "t"
    /// An image, drawn from a resource when one was captured or as a placeholder otherwise.
    case image = "i"
    /// Content the SDK cannot see into, such as a web view, a remote view or a Metal layer.
    case placeholder = "p"
    /// The software keyboard, which draws out of process.
    case keyboard = "k"
  }

  public var id: Int64
  public var kind: Kind
  public var frame: ReplayRect
  /// The visible part of `frame`, when ancestors clip it.
  public var clip: ReplayRect?
  /// The path an ancestor's mask clips the wireframe to, within `clip`.
  public var clipPath: ReplayClipPath?
  public var background: ReplayColor?
  public var borderColor: ReplayColor?
  public var borderWidth: Double
  public var cornerRadius: Double
  public var opacity: Double
  public var text: ReplayText?
  /// The resource identifier of the captured image, when images are captured.
  public var imageId: String?
  /// What a placeholder stands for, such as `web` or `remote`.
  public var label: String?
  /// A gradient a shape paints over its background.
  public var gradient: ReplayGradient?
  /// A path a shape draws; players that read it skip `background`, which stands in for older players.
  public var path: ReplayPath?
  /// The source of an animated image; players that read it draw the animation instead of `imageId`'s frame.
  public var asset: ReplayAsset?
  /// The map a `map` placeholder stands for.
  public var map: ReplayMap?
  /// The playback of a `video` placeholder.
  public var video: ReplayVideo?

  public init(id: Int64, kind: Kind, frame: ReplayRect, clip: ReplayRect? = nil,
              background: ReplayColor? = nil, borderColor: ReplayColor? = nil, borderWidth: Double = 0,
              cornerRadius: Double = 0, opacity: Double = 1, text: ReplayText? = nil,
              imageId: String? = nil, label: String? = nil, gradient: ReplayGradient? = nil, path: ReplayPath? = nil,
              asset: ReplayAsset? = nil, map: ReplayMap? = nil, video: ReplayVideo? = nil, clipPath: ReplayClipPath? = nil) {
    self.id = id
    self.kind = kind
    self.frame = frame
    self.clip = clip
    self.background = background
    self.borderColor = borderColor
    self.borderWidth = borderWidth
    self.cornerRadius = cornerRadius
    self.opacity = opacity
    self.text = text
    self.imageId = imageId
    self.label = label
    self.gradient = gradient
    self.path = path
    self.asset = asset
    self.map = map
    self.clipPath = clipPath
    self.video = video
  }

  /// Labels of content the GPU draws outside the view tree. A snapshot of one travels as an image
  /// with its label, and as a placeholder with the same label where images are not captured.
  public static let surfaceLabels: Set<String> = ["metal", "opengl", "video", "scene", "sprite", "reality", "camera", "map"]

  /// The part of the screen the wireframe paints.
  public var visibleFrame: ReplayRect { clip.map { frame.intersection($0) } ?? frame }

  /// Whether the wireframe paints every pixel of its visible frame with an opaque colour.
  public var coversVisibleFrame: Bool {
    guard kind == .shape || kind == .keyboard, opacity >= 1, cornerRadius <= 0, path == nil, clipPath == nil else { return false }
    if gradient?.isOpaque == true { return true }
    return background?.isOpaque ?? (kind == .keyboard)
  }
}

/// The viewport a frame was captured in.
public struct ReplayViewport: Equatable, Sendable {
  public var width: Double
  public var height: Double
  public var scale: Double

  public init(width: Double, height: Double, scale: Double) {
    self.width = width
    self.height = height
    self.scale = scale
  }
}

/// One touch sample.
public struct ReplayTouch: Equatable, Sendable {
  public enum Phase: Int, Sendable {
    case down = 0, move = 1, up = 2
  }

  public var timestamp: Date
  public var phase: Phase
  public var x: Double
  public var y: Double

  public init(timestamp: Date, phase: Phase, x: Double, y: Double) {
    self.timestamp = timestamp
    self.phase = phase
    self.x = x
    self.y = y
  }
}

/// A completed tap, in absolute screen pixels as `app.screen.click` requires.
struct ReplayClick: Equatable, Sendable {
  var timestamp: Date
  var x: Int
  var y: Int
  /// The tapped view's accessibility identifier, which makes the tap an `app.widget.click`.
  var widgetId: String?
}

/// A Core Animation animation running when a frame was walked, so a player can animate between
/// walks instead of stepping. A player draws each wireframe the animation moves at time t from
/// what the frame holds at its own time t₀: `position` and `translation` add value(t) − value(t₀)
/// to the frame's origin; `opacity` multiplies opacity by value(t) / value(t₀); `scale` scales the
/// frame by value(t) / value(t₀) about `anchor`; `size`, `backgroundColor` and `cornerRadius` add
/// value(t) − value(t₀) and apply only to the animated layer's own wireframes.
public struct ReplayAnimation: Equatable, Sendable {
  public enum KeyPath: String, Sendable {
    /// `[x, y]` in points.
    case position
    /// `[width, height]` in points.
    case size = "bounds.size"
    /// `[opacity]`, 0...1.
    case opacity
    /// `[x, y]` in points.
    case translation = "transform.translation"
    /// `[x, y]` scale factors.
    case scale = "transform.scale"
    /// `[red, green, blue, alpha]`, 0...255.
    case backgroundColor
    /// `[radius]` in points.
    case cornerRadius
  }

  public var keyPath: KeyPath
  public var begin: Date
  /// One iteration, in seconds; for a spring, its settling duration.
  public var duration: TimeInterval
  public var from: [Double]?
  public var to: [Double]?
  public var keyframes: [[Double]]?
  public var keyTimes: [Double]?
  /// Cubic Bézier control points `[c1x, c1y, c2x, c2y]`; `nil` is linear.
  public var timing: [Double]?
  /// `[mass, stiffness, damping, initialVelocity]` for a spring, which replaces `timing`.
  public var spring: [Double]?
  public var repeatCount: Double
  public var autoreverses: Bool
  /// The point `scale` scales about, in screen points.
  public var anchor: [Double]?

  public init(keyPath: KeyPath, begin: Date, duration: TimeInterval, from: [Double]? = nil, to: [Double]? = nil,
              keyframes: [[Double]]? = nil, keyTimes: [Double]? = nil, timing: [Double]? = nil,
              spring: [Double]? = nil, repeatCount: Double = 0, autoreverses: Bool = false, anchor: [Double]? = nil) {
    self.keyPath = keyPath
    self.begin = begin
    self.duration = duration
    self.from = from
    self.to = to
    self.keyframes = keyframes
    self.keyTimes = keyTimes
    self.timing = timing
    self.spring = spring
    self.repeatCount = repeatCount
    self.autoreverses = autoreverses
    self.anchor = anchor
  }

  /// Whether the animation moves the animated layer's whole subtree, rather than only its own
  /// wireframes.
  public var movesSubtree: Bool {
    switch keyPath {
    case .position, .translation, .opacity, .scale: true
    case .size, .backgroundColor, .cornerRadius: false
    }
  }

  /// Core Animation repeats forever at `Float.greatestFiniteMagnitude`, a finite count.
  public var repeatsForever: Bool { !(repeatCount < 1e9) }

  /// When the animation stops changing, repeats and reversal included; never for one that repeats
  /// forever.
  public var end: Date {
    guard !repeatsForever else { return .distantFuture }
    return begin.addingTimeInterval(duration * max(1, repeatCount) * (autoreverses ? 2 : 1))
  }
}

/// What the capturer found moving wireframes as one: the animations of an ancestor layer, or a
/// scroll view's content offset. Wireframes list the groups they belong to.
public struct CapturedGroup: Equatable, Sendable {
  public var animations: [ReplayAnimation]
  /// The scroll view's wireframe identifier and content offset, in points.
  public var scroll: ReplayScroll?

  public init(animations: [ReplayAnimation] = [], scroll: ReplayScroll? = nil) {
    self.animations = animations
    self.scroll = scroll
  }
}

/// A scroll view's content offset when a frame was walked.
public struct ReplayScroll: Equatable, Sendable {
  public var containerId: Int64
  public var x: Double
  public var y: Double

  public init(containerId: Int64, x: Double, y: Double) {
    self.containerId = containerId
    self.x = x
    self.y = y
  }
}

/// A scroll view's content offset sampled between walks, at display rate while it moves.
public struct ReplayScrollSample: Equatable, Sendable {
  public var containerId: Int64
  public var timestamp: Date
  public var x: Double
  public var y: Double

  public init(containerId: Int64, timestamp: Date, x: Double, y: Double) {
    self.containerId = containerId
    self.timestamp = timestamp
    self.x = x
    self.y = y
  }
}

/// A run of wireframes, contiguous in paint order from `first` to `last`, that move together.
public struct ReplayRange: Equatable, Sendable {
  public var first: Int64
  public var last: Int64

  public init(first: Int64, last: Int64) {
    self.first = first
    self.last = last
  }
}

/// Everything visible on screen at one instant.
public struct ReplayFrame: Equatable, Sendable {
  public var timestamp: Date
  public var viewport: ReplayViewport
  /// The top view controller's type name, or another screen identity the capturer chose.
  public var screen: String?
  public var wireframes: [Wireframe]
  /// Animations running when the frame was walked, each with the wireframes it moves.
  public var animations: [(range: ReplayRange, animation: ReplayAnimation)]
  /// Scroll views' offsets when the frame was walked, each with the wireframes it scrolls.
  public var scrolls: [(range: ReplayRange, scroll: ReplayScroll)]

  public init(timestamp: Date, viewport: ReplayViewport, screen: String?, wireframes: [Wireframe],
              animations: [(range: ReplayRange, animation: ReplayAnimation)] = [],
              scrolls: [(range: ReplayRange, scroll: ReplayScroll)] = []) {
    self.timestamp = timestamp
    self.viewport = viewport
    self.screen = screen
    self.wireframes = wireframes
    self.animations = animations
    self.scrolls = scrolls
  }

  public static func == (lhs: ReplayFrame, rhs: ReplayFrame) -> Bool {
    lhs.timestamp == rhs.timestamp && lhs.viewport == rhs.viewport && lhs.screen == rhs.screen
      && lhs.wireframes == rhs.wireframes
      && lhs.animations.map(\.range) == rhs.animations.map(\.range) && lhs.animations.map(\.animation) == rhs.animations.map(\.animation)
      && lhs.scrolls.map(\.range) == rhs.scrolls.map(\.range) && lhs.scrolls.map(\.scroll) == rhs.scrolls.map(\.scroll)
  }
}

/// An image captured once per session and referenced by wireframes through its identifier.
public struct ReplayResource: Equatable, Sendable {
  public var id: String
  public var mimeType: String
  public var width: Int
  public var height: Int
  public var data: Data

  public init(id: String, mimeType: String, width: Int, height: Int, data: Data) {
    self.id = id
    self.mimeType = mimeType
    self.width = width
    self.height = height
    self.data = data
  }
}
