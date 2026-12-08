/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  import os
  import QuartzCore

  /// Counts the drawables each `CAMetalLayer` hands out, by wrapping `nextDrawable` once per
  /// process, so a walk can tell a Metal surface drew a frame since the last. A renderer asks for
  /// a drawable for each frame it presents, on whatever thread it renders on.
  enum ReplayMetalPresents {
    private nonisolated(unsafe) static var installed = false
    private nonisolated(unsafe) static let lock: os_unfair_lock_t = {
      let lock = os_unfair_lock_t.allocate(capacity: 1)
      lock.initialize(to: os_unfair_lock())
      return lock
    }()

    private nonisolated(unsafe) static var counts: [ObjectIdentifier: UInt64] = [:]
    /// Layers that are gone leave their counts behind, so past this many the counts start over.
    private static let maximumLayers = 64

    /// Wraps `nextDrawable`; later calls do nothing.
    @MainActor
    static func install() {
      guard !installed else { return }
      installed = true
      let selector = #selector(CAMetalLayer.nextDrawable)
      guard let method = class_getInstanceMethod(CAMetalLayer.self, selector) else { return }
      typealias Original = @convention(c) (CALayer, Selector) -> AnyObject?
      let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
      let wrapped: @convention(block) (CALayer) -> AnyObject? = { layer in
        presented(layer)
        return original(layer, selector)
      }
      method_setImplementation(method, imp_implementationWithBlock(wrapped))
    }

    /// The drawables `layer` has handed out since the counts last started over.
    static func count(of layer: CALayer) -> UInt64 {
      let key = ObjectIdentifier(layer)
      os_unfair_lock_lock(lock)
      defer { os_unfair_lock_unlock(lock) }
      return counts[key] ?? 0
    }

    private static func presented(_ layer: CALayer) {
      let key = ObjectIdentifier(layer)
      os_unfair_lock_lock(lock)
      defer { os_unfair_lock_unlock(lock) }
      if counts.count >= maximumLayers, counts[key] == nil { counts.removeAll(keepingCapacity: true) }
      counts[key, default: 0] &+= 1
    }
  }
#endif
