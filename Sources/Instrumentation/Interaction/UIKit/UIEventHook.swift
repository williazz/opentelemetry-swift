/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import ObjectiveC
  import UIKit

  /// Shows every event `UIApplication` dispatches to its observers before the app receives it.
  ///
  /// The first observer replaces `UIApplication.sendEvent(_:)` with an implementation that calls the
  /// observers and then the original, so one hook serves every instrumentation that watches touches.
  /// The replacement stays installed after the last observer leaves; it then only checks an empty list.
  @MainActor
  public enum UIEventHook {
    public typealias Observer = @MainActor (UIEvent) -> Void

    /// Removes its observer when passed to `removeObserver(_:)`.
    public struct Token: Hashable, Sendable {
      fileprivate let id: Int
    }

    private typealias SendEvent = @convention(c) (UIApplication, Selector, UIEvent) -> Void
    private nonisolated(unsafe) static var originalSendEvent: IMP?
    private static var observers: [(token: Token, observer: Observer)] = []
    private static var nextId = 0

    public static func addObserver(_ observer: @escaping Observer) -> Token {
      installIfNeeded()
      nextId += 1
      let token = Token(id: nextId)
      observers.append((token, observer))
      return token
    }

    public static func removeObserver(_ token: Token) {
      observers.removeAll { $0.token == token }
    }

    private static func installIfNeeded() {
      guard originalSendEvent == nil else { return }
      let selector = #selector(UIApplication.sendEvent(_:))
      guard let method = class_getInstanceMethod(UIApplication.self, selector) else { return }
      let replacement: @convention(block) (UIApplication, UIEvent) -> Void = { application, event in
        MainActor.assumeIsolated { UIEventHook.notify(event) }
        if let original = UIEventHook.originalSendEvent {
          unsafeBitCast(original, to: SendEvent.self)(application, selector, event)
        }
      }
      originalSendEvent = method_setImplementation(method, imp_implementationWithBlock(replacement))
    }

    private static func notify(_ event: UIEvent) {
      for entry in observers {
        entry.observer(event)
      }
    }
  }
#endif
