/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  import QuartzCore

  /// Notices when any layer lays out, redraws or gains an animation on the main thread, by
  /// wrapping those `CALayer` methods once per process, as Datadog's `ScreenChangeMonitor` does.
  /// It reports the first change after each `reset()`, so a burst of changes costs one callback.
  @MainActor
  final class ReplayChangeMonitor {
    private nonisolated(unsafe) static weak var active: ReplayChangeMonitor?
    private nonisolated(unsafe) static var installed = false
    private var pending = false
    private let onChange: @MainActor () -> Void

    init(onChange: @escaping @MainActor () -> Void) {
      self.onChange = onChange
      Self.install()
      Self.active = self
    }

    /// Arms the next callback; call it when the change has been acted on, as when a walk starts.
    func reset() {
      pending = false
    }

    private func notice() {
      guard !pending else { return }
      pending = true
      onChange()
    }

    private nonisolated static func layerChanged() {
      guard pthread_main_np() != 0 else { return }
      MainActor.assumeIsolated { active?.notice() }
    }

    private static func install() {
      guard !installed else { return }
      installed = true
      wrap(#selector(CALayer.layoutSublayers))
      wrap(#selector(CALayer.display))
      wrapAddAnimation()
    }

    private static func wrap(_ selector: Selector) {
      guard let method = class_getInstanceMethod(CALayer.self, selector) else { return }
      typealias Original = @convention(c) (CALayer, Selector) -> Void
      let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
      let wrapped: @convention(block) (CALayer) -> Void = { layer in
        original(layer, selector)
        layerChanged()
      }
      method_setImplementation(method, imp_implementationWithBlock(wrapped))
    }

    private static func wrapAddAnimation() {
      let selector = #selector(CALayer.add(_:forKey:))
      guard let method = class_getInstanceMethod(CALayer.self, selector) else { return }
      typealias Original = @convention(c) (CALayer, Selector, CAAnimation, NSString?) -> Void
      let original = unsafeBitCast(method_getImplementation(method), to: Original.self)
      let wrapped: @convention(block) (CALayer, CAAnimation, NSString?) -> Void = { layer, animation, key in
        original(layer, selector, animation, key)
        layerChanged()
      }
      method_setImplementation(method, imp_implementationWithBlock(wrapped))
    }
  }
#endif
