/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS) && canImport(WebKit)
  import Foundation
  import ObjectiveC
  import UIKit
  import WebKit

  /// Installs a policy-neutral bootstrap on the controller. Each frame gets settings for its own
  /// web view; the main frame returns batches under that attachment's generation.
  @MainActor
  final class ReplayWebViewBridge {
    static let handlerName = "otelSessionReplay"
    private static let settingsHandler = "otelSessionReplaySettings"
    private static let maskedWorld = WKContentWorld.world(name: "otelSessionReplayMasked")
    private static let stopScript = "window.__otelSessionReplayWeb?.stop()"
    private static let refresh = "__otelSessionReplayRefresh"
    private nonisolated(unsafe) static var proxyKey: UInt8 = 0

    private final class Attached {
      weak var view: WKWebView?
      let id: Int64
      let privacy: ReplayPrivacyOverride?
      let hierarchyPrivacy: ReplayPrivacyOverride?
      let generation = UUID().uuidString
      var scriptRevision = 0
      var stopped = false
      var assets = ReplayWebAssetLog()

      init(_ view: WKWebView, id: Int64, privacy: ReplayPrivacyOverride?, hierarchyPrivacy: ReplayPrivacyOverride?) {
        self.view = view
        self.id = id
        self.privacy = privacy
        self.hierarchyPrivacy = hierarchyPrivacy
      }
    }

    private let config: SessionReplayConfig
    private var attached: [ObjectIdentifier: Attached] = [:]
    /// Receives each batch the pages post.
    var onBatch: ((ReplayWebBatch) -> Void)?
    /// Whether the current session is replayed. Web views attach only while it is.
    var replaysSession: () -> Bool = { true }

    init(config: SessionReplayConfig) {
      self.config = config
    }

    func attach(_ webView: WKWebView, id: Int64, privacy: ReplayPrivacyOverride?) {
      let key = ObjectIdentifier(webView)
      let controller = webView.configuration.userContentController
      let existing = objc_getAssociatedObject(controller, &Self.proxyKey) as? ReplayWebMessageProxy
      let hierarchyPrivacy = Self.hierarchyPrivacy(of: webView)
      guard privacy != .hide, hierarchyPrivacy != .hide else {
        if let removed = attached.removeValue(forKey: key), removed.view === webView {
          webView.evaluateJavaScript("window.\(Self.refresh)?.(false)", in: nil, in: world(for: removed)) { _ in }
        }
        return
      }
      guard replaysSession() else { return }
      let proxy: ReplayWebMessageProxy
      if let existing {
        proxy = existing
      } else {
        proxy = ReplayWebMessageProxy()
        objc_setAssociatedObject(controller, &Self.proxyKey, proxy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        for (world, source) in Self.bootstraps {
          controller.add(proxy, contentWorld: world, name: Self.handlerName)
          controller.addScriptMessageHandler(proxy, contentWorld: world, name: Self.settingsHandler)
          proxy.scripts.append(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
        }
      }
      let installed = controller.userScripts
      for script in proxy.scripts where !installed.reversed().contains(where: { $0 === script }) {
        controller.addUserScript(script)
        proxy.scriptRevision += 1
      }
      let effective = hierarchyPrivacy == .mask ? ReplayPrivacyOverride.mask : privacy
      if let entry = attached[key], entry.view === webView, entry.id == id, entry.privacy == effective,
         entry.hierarchyPrivacy == hierarchyPrivacy, proxy.bridges.object(forKey: webView) === self {
        guard entry.scriptRevision != proxy.scriptRevision else { return }
      } else {
        attached = attached.filter { $0.value.view != nil }
        attached[key] = Attached(webView, id: id, privacy: effective, hierarchyPrivacy: hierarchyPrivacy)
        proxy.bridges.setObject(self, forKey: webView)
      }
      attached[key]?.scriptRevision = proxy.scriptRevision
      for (world, source) in Self.bootstraps {
        webView.evaluateJavaScript(source, in: nil, in: world) { _ in }
      }
    }

    /// Asks every attached page for a full snapshot, or to start again if it stopped, as when a
    /// replayed session starts or the app returns to the foreground.
    func checkoutAll() {
      for entry in attached.values {
        guard let view = entry.view,
              let proxy = objc_getAssociatedObject(view.configuration.userContentController, &Self.proxyKey) as? ReplayWebMessageProxy,
              proxy.bridges.object(forKey: view) === self else { continue }
        entry.stopped = false
        entry.assets = ReplayWebAssetLog()
        view.evaluateJavaScript("window.\(Self.refresh)?.(true)", in: nil, in: world(for: entry)) { _ in }
      }
    }

    private static func hierarchyPrivacy(of view: WKWebView) -> ReplayPrivacyOverride? {
      var nearest: ReplayPrivacyOverride?
      var ancestor: UIView? = view
      while let current = ancestor {
        if let privacy = current.sessionReplayPrivacy {
          if privacy == .hide { return .hide }
          if nearest == nil { nearest = privacy }
        }
        ancestor = current.superview
      }
      return nearest
    }

    private func world(for entry: Attached) -> WKContentWorld {
      entry.privacy == .mask || (entry.privacy == nil && config.privacy.text == .all) ? Self.maskedWorld : .page
    }

    private func entry(for message: WKScriptMessage) -> Attached? {
      guard let webView = message.webView else { return nil }
      let key = ObjectIdentifier(webView)
      guard let entry = attached[key], entry.view === webView, message.world == world(for: entry) else { return nil }
      guard Self.hierarchyPrivacy(of: webView) == entry.hierarchyPrivacy else {
        attached.removeValue(forKey: key)
        webView.evaluateJavaScript("window.\(Self.refresh)?.(false)", in: nil, in: message.world) { _ in }
        return nil
      }
      return entry
    }

    fileprivate func settings(for message: WKScriptMessage) -> [String: Any]? {
      guard let entry = entry(for: message), replaysSession() else { return nil }
      return [
        "handler": Self.handlerName, "generation": entry.generation,
        "maskText": message.world == Self.maskedWorld,
        "maskInputs": entry.privacy != nil || config.privacy.text != .none,
        "blockImages": entry.privacy == .mask || config.privacy.images == .placeholder,
        "bytesPerMinute": config.webViewBytesPerMinute, "checkoutMs": Int(config.fullSnapshotInterval * 1000),
        "flushMs": 1000, "maximumBatchEvents": 500,
      ]
    }

    fileprivate func received(_ message: WKScriptMessage) {
      guard message.frameInfo.isMainFrame, let entry = entry(for: message), let webView = entry.view,
            let body = message.body as? [String: Any], (body["g"] as? String) == entry.generation,
            let events = body["e"] as? String,
            let timestamp = (body["t"] as? NSNumber)?.doubleValue, timestamp.isFinite else { return }
      guard replaysSession() else {
        if !entry.stopped {
          entry.stopped = true
          webView.evaluateJavaScript(Self.stopScript, in: nil, in: message.world) { _ in }
        }
        return
      }
      var posted = events
      if var hashed = body["a"] as? [[String]], let origin = body["o"] as? String,
         let hashedAt = (body["at"] as? NSNumber)?.int64Value {
        if message.world == Self.maskedWorld {
          let images = entry.privacy != .mask && config.privacy.images == .content
          hashed = origin == "otel-asset://replay/" ? hashed.filter { Self.maskedAsset($0, images: images) } : []
        }
        posted = entry.assets.appending(hashed, origin: origin, timestampMs: hashedAt, to: events)
      }
      let insets = webView.scrollView.adjustedContentInset
      onBatch?(ReplayWebBatch(viewId: entry.id, timestamp: Date(timeIntervalSince1970: timestamp / 1000), events: posted,
                              insets: [insets.top, insets.left, insets.bottom, insets.right].map { Double($0) }))
    }

    private static let imageTypes: Set<String> = [
      "image/png", "image/apng", "image/gif", "image/jpeg", "image/webp", "image/avif", "image/bmp",
      "image/svg+xml", "image/x-icon", "image/vnd.microsoft.icon",
    ]
    private static let fontTypes: Set<String> = ["font/woff", "font/woff2", "font/ttf", "font/otf"]

    private static func maskedAsset(_ asset: [String], images: Bool) -> Bool {
      guard asset.count == 3, fontTypes.contains(asset[2]) || (images && imageTypes.contains(asset[2])) else { return false }
      let name = asset[0].utf8, digest = asset[1].utf8
      return (1 ... 64).contains(name.count) && name.allSatisfy { (48 ... 57).contains($0) || (97 ... 122).contains($0) }
        && digest.count == 64 && digest.allSatisfy { (48 ... 57).contains($0) || (97 ... 102).contains($0) }
    }

    private static let bootstraps = [(WKContentWorld.page, bootstrap(channel: "page")),
                                     (maskedWorld, bootstrap(channel: "masked"))]

    private static func bootstrap(channel: String) -> String {
      let source = ReplayWebCaptureScript.source.replacingOccurrences(of: ReplayWebCaptureScript.configToken, with: "settings")
      return """
      (() => {
        if (window.\(refresh)) { window.\(refresh)(false); return; }
        const signal = '\(refresh).\(channel)';
        let request = 0;
        let firstGeneration;
        async function configure(checkout, children) {
          const sequence = ++request;
          let settings;
          try { settings = await window.webkit.messageHandlers.\(settingsHandler).postMessage(null); } catch {}
          if (sequence !== request) return;
          const previous = window.__otelSessionReplayWeb;
          if (!settings) {
            if (!previous) return;
            previous.retire();
          }
          else if (previous?.generation === settings.generation) {
            if (checkout) previous.checkout();
            return;
          }
          else {
            firstGeneration ??= settings.generation;
            settings.crossOriginFrames = settings.generation === firstGeneration;
            \(source)
          }
          if (children) for (let i = 0; i < frames.length; ++i) frames[i].postMessage(signal, '*');
        }
        window.\(refresh) = checkout => configure(checkout, true);
        addEventListener('message', event => {
          if (parent !== window && event.source === parent && event.data === signal) configure(false, true);
        });
        addEventListener('pageshow', event => { if (event.persisted) configure(false, true); });
        configure(false, true);
      })();
      """
    }
  }

  /// Shared controllers route by the actual view that sent the message; neither owner is retained.
  @MainActor
  private final class ReplayWebMessageProxy: NSObject, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    let bridges = NSMapTable<WKWebView, ReplayWebViewBridge>.weakToWeakObjects()
    var scripts: [WKUserScript] = []
    var scriptRevision = 0

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
      guard let view = message.webView else { return }
      bridges.object(forKey: view)?.received(message)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
      guard let view = message.webView, let settings = bridges.object(forKey: view)?.settings(for: message) else {
        replyHandler(NSNull(), nil)
        return
      }
      replyHandler(settings, nil)
    }
  }
#endif
