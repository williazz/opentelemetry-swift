/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// The change from one frame's wireframes to the next.
///
/// A player applies it in three steps: drop `removals`, insert each of `additions` after the
/// wireframe named by its `previousId` (at the front when `nil`), in order, then apply `updates`.
public struct WireframeMutation: Equatable, Sendable {
  public struct Addition: Equatable, Sendable {
    public var previousId: Int64?
    public var wireframe: Wireframe
  }

  /// The properties of one wireframe that changed, each `nil` when unchanged.
  public struct Update: Equatable, Sendable {
    public var id: Int64
    public var kind: Wireframe.Kind?
    public var frame: ReplayRect?
    /// `.some(nil)` removes the clip.
    public var clip: ReplayRect??
    public var background: ReplayColor??
    public var borderColor: ReplayColor??
    public var borderWidth: Double?
    public var cornerRadius: Double?
    public var opacity: Double?
    public var text: ReplayText??
    public var imageId: String??
    public var label: String??
    public var gradient: ReplayGradient??
    public var path: ReplayPath??
    public var asset: ReplayAsset??
    public var map: ReplayMap??
    /// `.some(nil)` removes the clip path.
    public var clipPath: ReplayClipPath??
    public var video: ReplayVideo??

    init(id: Int64) { self.id = id }

    var isEmpty: Bool {
      kind == nil && frame == nil && clip == nil && background == nil && borderColor == nil &&
        borderWidth == nil && cornerRadius == nil && opacity == nil && text == nil && imageId == nil && label == nil &&
        gradient == nil && path == nil && asset == nil && map == nil && video == nil && clipPath == nil
    }
  }

  public var additions: [Addition] = []
  public var removals: [Int64] = []
  public var updates: [Update] = []

  public var isEmpty: Bool { additions.isEmpty && removals.isEmpty && updates.isEmpty }
}

enum WireframeDiff {
  /// Computes the mutation that turns `old` into `new`. Both lists must hold unique identifiers.
  static func mutation(from old: [Wireframe], to new: [Wireframe]) -> WireframeMutation {
    var oldIndex: [Int64: Int] = [:]
    oldIndex.reserveCapacity(old.count)
    for (index, wireframe) in old.enumerated() { oldIndex[wireframe.id] = index }

    // Wireframes kept in place are the longest run of common ones whose relative order did not
    // change; any other common wireframe moved, which travels as a removal and an addition.
    let common = new.compactMap { oldIndex[$0.id] }
    let kept = Set(longestIncreasingSubsequence(common).map { old[$0].id })

    var mutation = WireframeMutation()
    let newIds = Set(new.map(\.id))
    for wireframe in old where !newIds.contains(wireframe.id) || !kept.contains(wireframe.id) {
      mutation.removals.append(wireframe.id)
    }
    var previousId: Int64?
    for wireframe in new {
      if kept.contains(wireframe.id), let index = oldIndex[wireframe.id] {
        let update = Self.update(from: old[index], to: wireframe)
        if !update.isEmpty { mutation.updates.append(update) }
      } else {
        mutation.additions.append(.init(previousId: previousId, wireframe: wireframe))
      }
      previousId = wireframe.id
    }
    return mutation
  }

  /// Applies `mutation` to `wireframes`, as a player does.
  static func apply(_ mutation: WireframeMutation, to wireframes: [Wireframe]) -> [Wireframe] {
    let removed = Set(mutation.removals)
    var result = wireframes.filter { !removed.contains($0.id) }
    for addition in mutation.additions {
      if let previousId = addition.previousId, let index = result.firstIndex(where: { $0.id == previousId }) {
        result.insert(addition.wireframe, at: index + 1)
      } else {
        result.insert(addition.wireframe, at: 0)
      }
    }
    var position: [Int64: Int] = [:]
    for (index, wireframe) in result.enumerated() { position[wireframe.id] = index }
    for update in mutation.updates {
      guard let index = position[update.id] else { continue }
      var wireframe = result[index]
      if let kind = update.kind { wireframe.kind = kind }
      if let frame = update.frame { wireframe.frame = frame }
      if let clip = update.clip { wireframe.clip = clip }
      if let background = update.background { wireframe.background = background }
      if let borderColor = update.borderColor { wireframe.borderColor = borderColor }
      if let borderWidth = update.borderWidth { wireframe.borderWidth = borderWidth }
      if let cornerRadius = update.cornerRadius { wireframe.cornerRadius = cornerRadius }
      if let opacity = update.opacity { wireframe.opacity = opacity }
      if let text = update.text { wireframe.text = text }
      if let imageId = update.imageId { wireframe.imageId = imageId }
      if let label = update.label { wireframe.label = label }
      if let gradient = update.gradient { wireframe.gradient = gradient }
      if let path = update.path { wireframe.path = path }
      if let asset = update.asset { wireframe.asset = asset }
      if let map = update.map { wireframe.map = map }
      if let clipPath = update.clipPath { wireframe.clipPath = clipPath }
      if let video = update.video { wireframe.video = video }
      result[index] = wireframe
    }
    return result
  }

  private static func update(from old: Wireframe, to new: Wireframe) -> WireframeMutation.Update {
    var update = WireframeMutation.Update(id: new.id)
    if old.kind != new.kind { update.kind = new.kind }
    if old.frame != new.frame { update.frame = new.frame }
    if old.clip != new.clip { update.clip = .some(new.clip) }
    if old.background != new.background { update.background = .some(new.background) }
    if old.borderColor != new.borderColor { update.borderColor = .some(new.borderColor) }
    if old.borderWidth != new.borderWidth { update.borderWidth = new.borderWidth }
    if old.cornerRadius != new.cornerRadius { update.cornerRadius = new.cornerRadius }
    if old.opacity != new.opacity { update.opacity = new.opacity }
    if old.text != new.text { update.text = .some(new.text) }
    if old.imageId != new.imageId { update.imageId = .some(new.imageId) }
    if old.label != new.label { update.label = .some(new.label) }
    if old.gradient != new.gradient { update.gradient = .some(new.gradient) }
    if old.path != new.path { update.path = .some(new.path) }
    if old.asset != new.asset { update.asset = .some(new.asset) }
    if old.map != new.map { update.map = .some(new.map) }
    if old.clipPath != new.clipPath { update.clipPath = .some(new.clipPath) }
    if old.video != new.video { update.video = .some(new.video) }
    return update
  }

  /// The positions in `values` of one longest strictly increasing subsequence, O(n log n).
  static func longestIncreasingSubsequence(_ values: [Int]) -> [Int] {
    guard !values.isEmpty else { return [] }
    var tails: [Int] = []
    var tailPositions: [Int] = []
    var predecessor = [Int](repeating: -1, count: values.count)
    for (position, value) in values.enumerated() {
      var low = 0, high = tails.count
      while low < high {
        let mid = (low + high) / 2
        if tails[mid] < value { low = mid + 1 } else { high = mid }
      }
      if low > 0 { predecessor[position] = tailPositions[low - 1] }
      if low == tails.count {
        tails.append(value)
        tailPositions.append(position)
      } else {
        tails[low] = value
        tailPositions[low] = position
      }
    }
    var result: [Int] = []
    var position = tailPositions.last ?? -1
    while position >= 0 {
      result.append(values[position])
      position = predecessor[position]
    }
    return result.reversed()
  }
}
