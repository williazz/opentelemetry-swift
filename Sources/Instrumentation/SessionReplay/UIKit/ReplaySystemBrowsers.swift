/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS) && canImport(SafariServices) && canImport(AuthenticationServices)
  import AuthenticationServices
  import Foundation
  import ObjectiveC
  import SafariServices
  import UIKit

  /// Labels the placeholders of the browsers the system draws for the app out of process, which no
  /// script can reach: `SFSafariViewController` and the sheet of an `ASWebAuthenticationSession`.
  /// Neither exposes its URL, so `rememberHosts()` wraps their initializers to keep the URL's host.
  @MainActor
  enum ReplaySystemBrowsers {
    private nonisolated(unsafe) static var hostKey: UInt8 = 0
    private nonisolated(unsafe) static var authenticationHost: String?
    private static var remembering = false

    /// The placeholder label for a view inside a system browser, `safari` or `sign-in`, and the
    /// host of the page it opened with, when known.
    static func placeholder(for view: UIView) -> (label: String, host: String?)? {
      var responder: UIResponder? = view
      while let current = responder {
        if NSStringFromClass(type(of: current)).contains("Authentication") {
          return ("sign-in", host(of: current) ?? authenticationHost)
        }
        if let safari = current as? SFSafariViewController { return ("safari", host(of: safari)) }
        responder = current.next
      }
      return nil
    }

    /// Wraps `SFSafariViewController.init(url:configuration:)` and `ASWebAuthenticationSession`'s
    /// initializers so each keeps the host of its URL. Call once, on the main thread.
    static func rememberHosts() {
      guard !remembering else { return }
      remembering = true
      wrapInitializer(of: SFSafariViewController.self, "initWithURL:configuration:") { object, url in
        objc_setAssociatedObject(object, &hostKey, url.host, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
      }
      for selector in ["initWithURL:callbackURLScheme:completionHandler:", "initWithURL:callback:completionHandler:"] {
        wrapInitializer(of: ASWebAuthenticationSession.self, selector) { _, url in authenticationHost = url.host }
      }
    }

    private static func host(of object: AnyObject) -> String? {
      objc_getAssociatedObject(object, &hostKey) as? String
    }

    /// Replaces an initializer whose first argument is a URL and that takes two arguments after it with one that
    /// calls the original, then `remember`. `self` and the result pass through unretained, as the init family's
    /// ownership rules need: the original consumes `self` and returns the result retained.
    private static func wrapInitializer(of type: AnyClass, _ name: String, remember: @escaping @MainActor (AnyObject, URL) -> Void) {
      let selector = NSSelectorFromString(name)
      guard let method = class_getInstanceMethod(type, selector) else { return }
      typealias Initializer = @convention(c) (Unmanaged<AnyObject>, Selector, NSURL, AnyObject?, AnyObject?) -> Unmanaged<AnyObject>?
      let original = unsafeBitCast(method_getImplementation(method), to: Initializer.self)
      let wrapped: @convention(block) (Unmanaged<AnyObject>, NSURL, AnyObject?, AnyObject?) -> Unmanaged<AnyObject>? = { object, url, first, second in
        let result = original(object, selector, url, first, second)
        if let result, Thread.isMainThread {
          MainActor.assumeIsolated { remember(result.takeUnretainedValue(), url as URL) }
        }
        return result
      }
      method_setImplementation(method, imp_implementationWithBlock(wrapped))
    }
  }
#endif
