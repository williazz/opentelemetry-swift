/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import Foundation
  import UIKit

  /// Wireframes another renderer draws inside one host view that the view walk can't see into,
  /// such as Flutter's view, which draws every widget into one Metal layer. Set it on the host with
  /// `UIView.sessionReplayContent`; each walk then draws its wireframes in place of the host's
  /// placeholder, and the host's subviews above them.
  ///
  /// Wireframes are in the host's coordinate space, in points and paint order. Each identifier must
  /// be unique within the content, below 2³², and stable while its element is on screen, so the
  /// player reads a moved element as an update rather than a removal and an addition. Text keeps
  /// its value and role: masking, culling and overrides apply as they do to views.
  @MainActor
  public final class ReplayEmbeddedContent {
    public private(set) var wireframes: [CapturedWireframe] = []
    /// Images drawn by image wireframes, by index into `wireframes`, used when
    /// `privacy.images` is `.content`.
    public private(set) var images: [Int: UIImage] = [:]
    /// Whether the last walk that reached the host sends image content, so a renderer reads
    /// pixels only then.
    public private(set) var capturesImages = false
    /// A screen name the renderer chose, such as a route name, used while the host is the top view
    /// controller's view.
    public private(set) var screen: String?
    /// Seconds of system uptime of the last walk that reached the host, or `nil` if none has.
    public private(set) var lastWalked: TimeInterval?
    private var pendingMainThreadMicros = 0
    var onChange: (@MainActor () -> Void)?

    public init() {}

    /// Replaces the content and brings the next walk forward. `mainThreadMicros` is the main-thread
    /// time the renderer spent producing it, counted with the next walk's.
    public func update(_ wireframes: [CapturedWireframe], images: [Int: UIImage] = [:], screen: String? = nil,
                       mainThreadMicros: Int = 0) {
      self.wireframes = wireframes
      self.images = images
      self.screen = screen
      pendingMainThreadMicros += max(0, mainThreadMicros)
      onChange?()
    }

    /// Whether a walk reached the host within `seconds`, so a renderer can stop producing content
    /// nobody records.
    public func wasWalked(within seconds: TimeInterval) -> Bool {
      guard let lastWalked else { return false }
      return ReplayPipeline.systemUptime() - lastWalked <= seconds
    }

    func walked(capturesImages: Bool, onChange: @escaping @MainActor () -> Void) -> Int {
      lastWalked = ReplayPipeline.systemUptime()
      self.capturesImages = capturesImages
      self.onChange = onChange
      defer { pendingMainThreadMicros = 0 }
      return pendingMainThreadMicros
    }
  }

  public extension UIView {
    /// Wireframes another renderer supplies for what this view draws, or `nil` to walk the view as
    /// usual.
    @MainActor
    var sessionReplayContent: ReplayEmbeddedContent? {
      get { objc_getAssociatedObject(self, &replayContentKey) as? ReplayEmbeddedContent }
      set { objc_setAssociatedObject(self, &replayContentKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
  }

  private nonisolated(unsafe) var replayContentKey: UInt8 = 0
#endif
