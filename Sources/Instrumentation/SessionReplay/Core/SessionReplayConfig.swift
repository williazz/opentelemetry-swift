/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// How replay treats one view and everything inside it, overriding `SessionReplayConfig.privacy`.
/// The nearest enclosing override wins. Secure text stays masked under every override.
public enum ReplayPrivacyOverride: String, Sendable {
  /// Masks all text and draws images as placeholders.
  case mask
  /// Sends text as shown and images as `privacy.images` allows.
  case unmask
  /// Draws the view as an empty placeholder, captures nothing inside it, and drops touches on it.
  case hide
}

/// What replay hides before a frame leaves the capture queue.
public struct ReplayPrivacy: Equatable, Sendable {
  /// Which text replay replaces with its length.
  public enum TextMasking: String, Sendable {
    /// Every label, button title, text view and input. The default.
    case all
    /// Only text the user can edit. Static text is sent as shown.
    case inputs
    /// Nothing but secure text entry, which is always masked.
    case none
  }

  /// How replay draws images.
  public enum ImageCapture: String, Sendable {
    /// A box the size of the image. The default.
    case placeholder
    /// A downscaled copy, sent once per session as a `session.replay.resource` record and then
    /// referenced by its content hash.
    case content
  }

  /// What replay sends about a map view, such as `MKMapView` or SwiftUI's `Map`.
  public enum MapCapture: String, Sendable {
    /// A box labelled `map`, with the app's annotation views drawn over it. The default.
    case placeholder
    /// Also the map's centre, span, heading, pitch and type, which say where the user is looking.
    /// Dropped where text is masked.
    case camera
  }

  /// What replay sends about an `AVPlayerLayer`.
  public enum VideoCapture: String, Sendable {
    /// Playback state, time, rate and length, where text is shown. The default.
    case state
    /// Also the media's scheme, host and path, never its query, user or fragment, and only for
    /// `http` and `https` media.
    case source
  }

  /// How replay draws content the GPU renders outside the view tree: Metal, OpenGL, video,
  /// SpriteKit, SceneKit and RealityKit views, and maps without a recorded camera.
  public enum SurfaceCapture: String, Sendable {
    /// A box labelled with what it stands for. The default.
    case placeholder
    /// A snapshot of the surface so coarse it reads as a blur: one pixel per 8 points.
    /// Needs `images` set to `content`.
    case blurred
    /// A snapshot up to `SessionReplayConfig.maximumSurfaceDimension` pixels. Needs `images` set
    /// to `content`.
    case content
  }

  public var text: TextMasking
  public var images: ImageCapture
  public var maps: MapCapture
  public var video: VideoCapture
  public var surfaces: SurfaceCapture

  public init(text: TextMasking = .all, images: ImageCapture = .placeholder, maps: MapCapture = .placeholder,
              video: VideoCapture = .state, surfaces: SurfaceCapture = .placeholder) {
    self.text = text
    self.images = images
    self.maps = maps
    self.video = video
    self.surfaces = surfaces
  }

  /// Whether GPU surfaces are snapshotted: `surfaces` asks for it and `images` allows it.
  var snapshotsSurfaces: Bool { surfaces != .placeholder && images == .content }

  public static let `default` = ReplayPrivacy()
}

/// How often and how much a `SessionReplayInstrumentation` captures.
public struct SessionReplayConfig: Sendable {
  /// The fraction of sessions to replay, 0...1, decided once per `session.id`.
  public var sampleRate: Double
  /// What to mask. Masking text and showing images as placeholders is the default.
  public var privacy: ReplayPrivacy
  /// The shortest time between two view-tree walks, in seconds.
  public var minimumInterval: TimeInterval
  /// The longest time between two walks, in seconds: while the screen stays unchanged, and when
  /// walks outrun the main-thread budget. A change that no touch announces waits at most this long.
  public var maximumInterval: TimeInterval
  /// The largest share of main-thread time walks may take, 0...1. Walks may spend up to 100 ms
  /// saved while idle, so one slow walk doesn't pause replay; past that, the interval stretches
  /// until the cost fits, up to `maximumInterval`.
  public var mainThreadBudget: Double
  /// Seconds between full snapshots when only mutations would otherwise be sent, so a player can
  /// start mid-session and lost records stop mattering.
  public var fullSnapshotInterval: TimeInterval
  /// The most wireframes one frame keeps; the rest, topmost first, are dropped.
  public var maximumWireframes: Int
  /// The longest edge of a captured image, in pixels, when images are captured.
  public var maximumImageDimension: Int
  /// Whether to record touch samples and emit completed taps as click events. Off by default:
  /// exact tap positions on a custom PIN pad or keypad give its code away, and replay can't tell
  /// such a pad from any other buttons. Even when on, touches are dropped while a secure or
  /// sensitive field is editing and on views hidden with `ReplayPrivacyOverride.hide`.
  public var recordsTouches: Bool
  /// Whether a layer's layout, display or new animation brings the next walk forward, rather than
  /// waiting for the next poll. Walks still keep `minimumInterval` apart and within the budget.
  public var walksOnChange: Bool
  /// Whether running Core Animation animations are sent as declarations a player can animate
  /// between walks, rather than only sampled by walks.
  public var capturesAnimations: Bool
  /// Whether scroll views' content offsets are sampled at display rate while they move and sent
  /// with the next record, so a player can scroll between walks.
  public var samplesScrolling: Bool
  /// The longest edge of a surface snapshot, in pixels, when `privacy.surfaces` is `content`.
  public var maximumSurfaceDimension: Int
  /// The shortest time between two snapshots of one surface, in seconds. A surface is snapshotted
  /// once it has been on screen for a second, then again only after the screen changes, and at
  /// most this often.
  public var surfaceSnapshotInterval: TimeInterval
  /// Whether pages in `WKWebView`s are recorded with rrweb, injected into each web view the walk
  /// meets, and sent as `session.replay.web` records. Off by default: the recorder runs inside the
  /// page. Masking follows `privacy` and the web view's `ReplayPrivacyOverride`.
  public var capturesWebViews: Bool
  /// The most bytes of rrweb events each web view sends per minute. Past it, the page drops events
  /// until its budget refills and then sends a full snapshot.
  public var webViewBytesPerMinute: Int

  public init(sampleRate: Double = 1,
              privacy: ReplayPrivacy = .default,
              minimumInterval: TimeInterval = 0.25,
              maximumInterval: TimeInterval = 0.8,
              mainThreadBudget: Double = 0.02,
              fullSnapshotInterval: TimeInterval = 60,
              maximumWireframes: Int = 1500,
              maximumImageDimension: Int = 96,
              recordsTouches: Bool = false,
              walksOnChange: Bool = false,
              capturesAnimations: Bool = false,
              samplesScrolling: Bool = false,
              maximumSurfaceDimension: Int = 320,
              surfaceSnapshotInterval: TimeInterval = 2,
              capturesWebViews: Bool = false,
              webViewBytesPerMinute: Int = 2_000_000) {
    self.sampleRate = max(0, min(1, sampleRate))
    self.privacy = privacy
    self.minimumInterval = max(0.05, minimumInterval)
    self.maximumInterval = max(self.minimumInterval, maximumInterval)
    self.mainThreadBudget = max(0.001, min(1, mainThreadBudget))
    self.fullSnapshotInterval = max(1, fullSnapshotInterval)
    self.maximumWireframes = max(1, maximumWireframes)
    self.maximumImageDimension = max(8, maximumImageDimension)
    self.recordsTouches = recordsTouches
    self.walksOnChange = walksOnChange
    self.capturesAnimations = capturesAnimations
    self.samplesScrolling = samplesScrolling
    self.maximumSurfaceDimension = max(8, maximumSurfaceDimension)
    self.surfaceSnapshotInterval = max(0.1, surfaceSnapshotInterval)
    self.capturesWebViews = capturesWebViews
    self.webViewBytesPerMinute = max(10000, webViewBytesPerMinute)
  }

  public static let `default` = SessionReplayConfig()
}
