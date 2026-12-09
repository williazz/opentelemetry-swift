/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS) && canImport(WebKit)
  @testable import SessionReplay
  import UIKit
  import WebKit
  import XCTest

  /// Serves a 1×1 PNG for every `otelasset:` URL, so the page hashes it as a custom-scheme asset.
  private final class AssetScheme: NSObject, WKURLSchemeHandler {
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==")!

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
      guard let url = task.request.url else { return }
      task.didReceive(URLResponse(url: url, mimeType: "image/png", expectedContentLength: Self.png.count, textEncodingName: nil))
      task.didReceive(Self.png)
      task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
  }

  /// Loads a page seeded with tokens in its URL, attributes, style sheets and assets into a recorded
  /// `WKWebView`, and reads what the bridge hands the pipeline.
  @MainActor
  final class ReplayWebPrivacyTests: XCTestCase {
    private static let tokens = [
      "PAGEQTOK", "PAGEFRAGTOK", "HREFQTOK", "HREFFRAGTOK", "ALTTOK", "TITLETOK", "ARIATOK", "PLACEHOLDERTOK", "VALUETOK",
      "DESCTOK", "CSSQTOK", "FONTQTOK", "STYLEQTOK", "ASSETQTOK", "MAILTOK", "TEXTTOK", "MUTHREFTOK", "MUTALTTOK", "RULEQTOK",
    ]
    private static let page = """
    <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="description" content="DESCTOK"><link rel="stylesheet" href="https://example.test/s.css?v=CSSQTOK">
    <style>@font-face{font-family:X;src:url(https://example.test/f.woff?f=FONTQTOK)}</style></head>
    <body><p>TEXTTOK</p><a id="a" href="/next?q=HREFQTOK#HREFFRAGTOK">link</a> <a href="mailto:MAILTOK@example.com">mail</a>
    <img id="i" alt="ALTTOK" src="otelasset://store/pic.png?a=ASSETQTOK">
    <div title="TITLETOK" aria-label="ARIATOK" style="background:url('https://example.test/x.png?s=STYLEQTOK')">box</div>
    <input placeholder="PLACEHOLDERTOK"><button value="VALUETOK">go</button>
    <svg width="10" height="10"><defs><g id="icon"><rect width="5" height="5"/></g></defs><use href="#icon"/></svg></body></html>
    """
    private static let mutate = """
    document.getElementById("a").href = "/later?m=MUTHREFTOK";
    document.getElementById("i").alt = "MUTALTTOK";
    document.styleSheets[document.styleSheets.length - 1].insertRule(".r{background:url(/r.png?r=RULEQTOK)}", 0);
    true
    """

    private func record(text: ReplayPrivacy.TextMasking, until done: (String) -> Bool) async throws -> String {
      let config = SessionReplayConfig(privacy: ReplayPrivacy(text: text, images: .content), capturesWebViews: true)
      let bridge = ReplayWebViewBridge(config: config)
      var wire = ""
      bridge.onBatch = { wire += $0.events }
      let configuration = WKWebViewConfiguration()
      let scheme = AssetScheme()
      configuration.setURLSchemeHandler(scheme, forURLScheme: "otelasset")
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      let webView = WKWebView(frame: window.bounds, configuration: configuration)
      window.addSubview(webView)
      defer { window.isHidden = true }
      bridge.attach(webView, id: 83, privacy: nil)
      webView.loadHTMLString(Self.page, baseURL: URL(string: "https://example.test/page?t=PAGEQTOK#PAGEFRAGTOK"))
      try await waitUntil({ wire.contains("otel.asset") }, "the page's snapshot and asset")
      _ = try await webView.evaluateJavaScript(Self.mutate)
      try await waitUntil({ done(wire) }, "the page's mutations")
      return wire
    }

    private struct Timeout: Error, CustomStringConvertible {
      let description: String
    }

    private func waitUntil(_ condition: () -> Bool, _ what: String) async throws {
      let deadline = Date().addingTimeInterval(20)
      while !condition() {
        guard Date() < deadline else { throw Timeout(description: "WebKit did not deliver \(what) within 20 s") }
        try await Task.sleep(nanoseconds: 100_000_000)
      }
    }

    func testMaskedTextKeepsEveryTokenInAttributesAndUrlsOffTheWire() async throws {
      let wire = try await record(text: .all) { $0.contains("/later") && $0.contains("/r.png") }

      for token in Self.tokens { XCTAssertFalse(wire.contains(token), "\(token) reached the wire") }
      XCTAssertTrue(wire.contains("https://example.test/page"))
      XCTAssertTrue(wire.contains("otelasset://store/pic.png"))
      XCTAssertTrue(wire.contains("#icon"))
      XCTAssertTrue(wire.contains("width=device-width"))
    }

    func testUnmaskedTextSendsAttributesAndUrlsWhole() async throws {
      let wire = try await record(text: .none) { $0.contains("MUTHREFTOK") && $0.contains("RULEQTOK") }

      for token in ["PAGEQTOK", "HREFQTOK", "ALTTOK", "TITLETOK", "CSSQTOK", "STYLEQTOK", "ASSETQTOK", "TEXTTOK", "MUTALTTOK"] {
        XCTAssertTrue(wire.contains(token), "\(token) is missing")
      }
    }
  }
#endif
