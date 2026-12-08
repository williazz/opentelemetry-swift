/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// A wireframe as the capturer found it, before masking.
public struct CapturedWireframe: Sendable {
  /// What kind of text a wireframe carries, which decides how masking treats it.
  public enum TextRole: Int, Comparable, Sendable {
    case none
    case display
    case input
    case secure

    public static func < (lhs: TextRole, rhs: TextRole) -> Bool { lhs.rawValue < rhs.rawValue }
  }

  public var wireframe: Wireframe
  public var textRole: TextRole
  /// The override of the nearest enclosing view that has one.
  public var privacyOverride: ReplayPrivacyOverride?
  /// Indexes into `ReplayCapture.groups` of the groups this wireframe moves with.
  public var groups: [Int]

  public init(_ wireframe: Wireframe, textRole: TextRole = .none, privacyOverride: ReplayPrivacyOverride? = nil,
              groups: [Int] = []) {
    self.wireframe = wireframe
    self.textRole = textRole
    self.privacyOverride = privacyOverride
    self.groups = groups
  }
}

/// Turns captured wireframes into the frame replay sends: masked, without what is hidden behind
/// opaque wireframes above it, and bounded in size.
enum ReplayFrameBuilder {
  /// The most covering rectangles kept while culling, which bounds culling at O(n · 64).
  static let maximumCovers = 64

  static func frame(timestamp: Date, viewport: ReplayViewport, screen: String?,
                    captured: [CapturedWireframe], groups: [CapturedGroup] = [], privacy: ReplayPrivacy,
                    maximumWireframes: Int) -> ReplayFrame {
    let screenRect = ReplayRect(x: 0, y: 0, width: viewport.width, height: viewport.height)
    var kept: [Wireframe] = []
    kept.reserveCapacity(min(captured.count, maximumWireframes))
    var covers: [ReplayRect] = []
    var seen = Set<Int64>()
    var keptGroups: [[Int]] = []

    for item in captured.reversed() {
      guard seen.insert(item.wireframe.id).inserted else { continue }
      var wireframe = item.wireframe
      wireframe.frame = wireframe.frame.rounded
      let clip = (wireframe.clip ?? screenRect).intersection(screenRect).rounded
      let visible = wireframe.frame.intersection(clip)
      if visible.isEmpty { continue }
      wireframe.clip = clip.contains(wireframe.frame) ? nil : clip
      if covers.contains(where: { $0.contains(visible) }) { continue }
      mask(&wireframe, role: item.textRole, override: item.privacyOverride, privacy: privacy)
      if wireframe.coversVisibleFrame, covers.count < maximumCovers, visible.area >= 64 {
        covers.append(visible)
      }
      kept.append(wireframe)
      keptGroups.append(item.groups)
      if kept.count >= maximumWireframes { break }
    }
    kept.reverse()
    keptGroups.reverse()
    var ranges: [Int: ReplayRange] = [:]
    for (index, memberships) in keptGroups.enumerated() {
      let id = kept[index].id
      for group in memberships {
        if var range = ranges[group] { range.last = id; ranges[group] = range } else { ranges[group] = ReplayRange(first: id, last: id) }
      }
    }
    var animations: [(range: ReplayRange, animation: ReplayAnimation)] = []
    var scrolls: [(range: ReplayRange, scroll: ReplayScroll)] = []
    for (index, group) in groups.enumerated() {
      guard let range = ranges[index] else { continue }
      animations += group.animations.filter { $0.end > timestamp }.map { (range: range, animation: $0) }
      if let scroll = group.scroll { scrolls.append((range: range, scroll: scroll)) }
    }
    return ReplayFrame(timestamp: timestamp, viewport: viewport, screen: screen, wireframes: kept,
                       animations: animations, scrolls: scrolls)
  }

  /// The length every secure text is sent as, whatever its real length, as Datadog's
  /// fixed-length obfuscator does for sensitive fields.
  static let secureMaskedLength = 3

  static func mask(_ wireframe: inout Wireframe, role: CapturedWireframe.TextRole, override: ReplayPrivacyOverride? = nil,
                   privacy: ReplayPrivacy) {
    let forcesMask = override == .mask || override == .hide
    if privacy.images == .placeholder || forcesMask { wireframe.imageId = nil }
    if privacy.images == .placeholder || forcesMask || role >= .input { wireframe.path?.d = nil }
    if wireframe.kind == .image, wireframe.imageId == nil, let label = wireframe.label, Wireframe.surfaceLabels.contains(label) {
      wireframe.kind = .placeholder
    }
    if forcesMask || (privacy.text == .all && override != .unmask) {
      wireframe.map = nil
      wireframe.video = nil
    }
    guard var text = wireframe.text, let value = text.value else { return }
    let masked: Bool
    switch (role, override) {
    case (.secure, _): masked = true
    case (_, .mask), (_, .hide): masked = true
    case (_, .unmask): masked = false
    case (.input, nil): masked = privacy.text != .none
    case (.display, nil), (.none, nil): masked = privacy.text == .all
    }
    guard masked else { return }
    text.value = nil
    text.colorRuns = []
    text.maskedLength = role == .secure ? secureMaskedLength : value.count
    wireframe.text = text
  }
}
