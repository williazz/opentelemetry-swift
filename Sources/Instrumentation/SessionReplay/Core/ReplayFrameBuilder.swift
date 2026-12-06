/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// A wireframe as the capturer found it, before masking.
public struct CapturedWireframe: Sendable {
  /// What kind of text a wireframe carries, which decides how masking treats it.
  public enum TextRole: Sendable {
    case none
    case display
    case input
    case secure
  }

  public var wireframe: Wireframe
  public var textRole: TextRole

  public init(_ wireframe: Wireframe, textRole: TextRole = .none) {
    self.wireframe = wireframe
    self.textRole = textRole
  }
}

/// Turns captured wireframes into the frame replay sends: masked, without what is hidden behind
/// opaque wireframes above it, and bounded in size.
enum ReplayFrameBuilder {
  /// The most covering rectangles kept while culling, which bounds culling at O(n · 64).
  static let maximumCovers = 64

  static func frame(timestamp: Date, viewport: ReplayViewport, screen: String?,
                    captured: [CapturedWireframe], privacy: ReplayPrivacy, maximumWireframes: Int) -> ReplayFrame {
    let screenRect = ReplayRect(x: 0, y: 0, width: viewport.width, height: viewport.height)
    var kept: [Wireframe] = []
    kept.reserveCapacity(min(captured.count, maximumWireframes))
    var covers: [ReplayRect] = []
    var seen = Set<Int64>()

    for item in captured.reversed() {
      guard seen.insert(item.wireframe.id).inserted else { continue }
      var wireframe = item.wireframe
      wireframe.frame = wireframe.frame.rounded
      let clip = (wireframe.clip ?? screenRect).intersection(screenRect).rounded
      let visible = wireframe.frame.intersection(clip)
      if visible.isEmpty { continue }
      wireframe.clip = clip.contains(wireframe.frame) ? nil : clip
      if covers.contains(where: { $0.contains(visible) }) { continue }
      mask(&wireframe, role: item.textRole, privacy: privacy)
      if wireframe.coversVisibleFrame, covers.count < maximumCovers, visible.area >= 64 {
        covers.append(visible)
      }
      kept.append(wireframe)
      if kept.count >= maximumWireframes { break }
    }
    return ReplayFrame(timestamp: timestamp, viewport: viewport, screen: screen, wireframes: kept.reversed())
  }

  static func mask(_ wireframe: inout Wireframe, role: CapturedWireframe.TextRole, privacy: ReplayPrivacy) {
    if privacy.images == .placeholder { wireframe.imageId = nil }
    guard var text = wireframe.text, let value = text.value else { return }
    let masked: Bool
    switch role {
    case .secure: masked = true
    case .input: masked = privacy.text != .none
    case .display, .none: masked = privacy.text == .all
    }
    guard masked else { return }
    text.value = nil
    text.maskedLength = value.count
    wireframe.text = text
  }
}
