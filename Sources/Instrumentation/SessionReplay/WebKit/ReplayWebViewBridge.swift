/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS) && canImport(WebKit)
  import Foundation
  import ObjectiveC
  import WebKit

  /// Records the pages in `WKWebView`s with rrweb. The walk attaches each web view it meets: a user
  /// script starts rrweb at document start in every frame of later pages, and the current page gets
  /// the same script at once. The page batches events and posts them through a script message
  /// handler, which hands them to the pipeline tagged with the web view's placeholder id.
  @MainActor
  final class ReplayWebViewBridge {
    static let handlerName = "otelSessionReplay"
    private static let stopScript = "window.__otelSessionReplayWeb&&window.__otelSessionReplayWeb.stop()"
    private static let checkoutScript = "window.__otelSessionReplayWeb&&window.__otelSessionReplayWeb.checkout()"
    private nonisolated(unsafe) static var proxyKey: UInt8 = 0

    private struct Attached {
      weak var view: WKWebView?
      var id: Int64
    }

    private let config: SessionReplayConfig
    private var attached: [ObjectIdentifier: Attached] = [:]
    private var stopped: Set<ObjectIdentifier> = []
    private var assets: [ObjectIdentifier: ReplayWebAssetLog] = [:]
    /// Receives each batch the pages post.
    var onBatch: ((ReplayWebBatch) -> Void)?
    /// Whether the current session is replayed. Web views attach only while it is.
    var replaysSession: () -> Bool = { true }

    init(config: SessionReplayConfig) {
      self.config = config
    }

    /// Starts recording `webView`'s pages under the placeholder id `id`, once per web view.
    func attach(_ webView: WKWebView, id: Int64, privacy: ReplayPrivacyOverride?) {
      let key = ObjectIdentifier(webView)
      if let entry = attached[key], entry.view === webView { return }
      guard replaysSession() else { return }
      attached = attached.filter { $0.value.view != nil }
      attached[key] = Attached(view: webView, id: id)
      let source = script(privacy: privacy)
      let controller = webView.configuration.userContentController
      if let proxy = objc_getAssociatedObject(controller, &Self.proxyKey) as? ReplayWebMessageProxy {
        proxy.bridge = self
      } else {
        let proxy = ReplayWebMessageProxy(bridge: self)
        objc_setAssociatedObject(controller, &Self.proxyKey, proxy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        controller.add(proxy, contentWorld: .page, name: Self.handlerName)
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false,
                                              in: .page))
      }
      webView.evaluateJavaScript(source, in: nil, in: .page) { _ in }
    }

    /// Asks every attached page for a full snapshot, or to start again if it stopped, as when a
    /// replayed session starts or the app returns to the foreground.
    func checkoutAll() {
      stopped.removeAll()
      assets.removeAll()
      for entry in attached.values {
        entry.view?.evaluateJavaScript(Self.checkoutScript, in: nil, in: .page) { _ in }
      }
    }

    fileprivate func received(_ message: WKScriptMessage) {
      guard let webView = message.webView, message.frameInfo.isMainFrame else { return }
      let key = ObjectIdentifier(webView)
      guard let entry = attached[key], entry.view === webView,
            let body = message.body as? [String: Any],
            let events = body["e"] as? String,
            let timestamp = (body["t"] as? NSNumber)?.doubleValue else { return }
      guard replaysSession() else {
        if stopped.insert(key).inserted {
          webView.evaluateJavaScript(Self.stopScript, in: nil, in: .page) { _ in }
        }
        return
      }
      var posted = events
      if let hashed = body["a"] as? [[String]], let origin = body["o"] as? String,
         let hashedAt = (body["at"] as? NSNumber)?.int64Value {
        posted = assets[key, default: ReplayWebAssetLog()].appending(hashed, origin: origin, timestampMs: hashedAt, to: events)
      }
      let insets = webView.scrollView.adjustedContentInset
      onBatch?(ReplayWebBatch(viewId: entry.id, timestamp: Date(timeIntervalSince1970: timestamp / 1000), events: posted,
                              insets: [insets.top, insets.left, insets.bottom, insets.right].map { Double($0) }))
    }

    func script(privacy: ReplayPrivacyOverride?) -> String {
      let text = config.privacy.text
      let maskText = privacy == .mask || (privacy == nil && text == .all)
      let maskInputs = privacy != nil || text != .none
      let blockImages = privacy == .mask || config.privacy.images == .placeholder
      let keepsWhole = ProcessInfo.processInfo.environment["SESSION_REPLAY_WEB_KEEP_WHOLE"] == "on"
        || UserDefaults.standard.string(forKey: "SESSION_REPLAY_WEB_KEEP_WHOLE") == "on"
      let settings = """
      {"handler":"\(Self.handlerName)","maskText":\(maskText),"keepsWhole":\(keepsWhole),"maskInputs":\(maskInputs),"blockImages":\(blockImages),\
      "bytesPerMinute":\(config.webViewBytesPerMinute),"checkoutMs":\(Int(config.fullSnapshotInterval * 1000)),\
      "flushMs":1000,"maximumBatchEvents":500}
      """
      return ReplayWebCaptureScript.source.replacingOccurrences(of: ReplayWebCaptureScript.configToken, with: settings)
    }
  }

  /// Holds the bridge weakly, because the user content controller retains its handlers.
  @MainActor
  private final class ReplayWebMessageProxy: NSObject, WKScriptMessageHandler {
    weak var bridge: ReplayWebViewBridge?

    init(bridge: ReplayWebViewBridge) {
      self.bridge = bridge
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
      bridge?.received(message)
    }
  }
#endif
