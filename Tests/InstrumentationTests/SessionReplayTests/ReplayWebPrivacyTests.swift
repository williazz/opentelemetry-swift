/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS) && canImport(WebKit)
  @testable import SessionReplay
  import UIKit
  import WebKit
  import XCTest

  /// Serves the test page at `otelasset://store/page` and a 1×1 PNG at every other `otelasset:` URL, so the page's
  /// images are same-origin custom-scheme assets that it fetches and hashes.
  private final class AssetScheme: NSObject, WKURLSchemeHandler {
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg==")!
    let page: Data

    init(page: String) {
      self.page = Data(page.utf8)
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
      guard let url = task.request.url else { return }
      let isPage = url.path == "/page"
      let body = isPage ? page : Self.png
      let type = isPage ? "text/html; charset=utf-8" : "image/png"
      task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                      headerFields: ["Content-Type": type, "Content-Length": "\(body.count)"])!)
      task.didReceive(body)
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
    <img id="i" alt="ALTTOK" src="pic.png?a=ASSETQTOK">
    <div title="TITLETOK" aria-label="ARIATOK" style="background:url('https://example.test/x.png?s=STYLEQTOK')">box</div>
    <input placeholder="PLACEHOLDERTOK"><button value="VALUETOK">go</button>
    <svg width="10" height="10"><defs><g id="icon"><rect width="5" height="5"/></g></defs><use href="#icon"/></svg></body></html>
    """
    private static let mutate = """
    document.getElementById("a").href = "/later?m=MUTHREFTOK";
    document.getElementById("i").alt = "MUTALTTOK";
    document.styleSheets[document.styleSheets.length - 1].insertRule(".r{background:url(/r.png?r=RULEQTOK)}", 0);
    """

    private func record(text: ReplayPrivacy.TextMasking, until done: @escaping (String) -> Bool) -> String? {
      let config = SessionReplayConfig(privacy: ReplayPrivacy(text: text, images: .content))
      let bridge = ReplayWebViewBridge(config: config)
      var wire = ""
      var batches = 0
      bridge.onBatch = {
        wire += $0.events
        batches += 1
      }
      let configuration = WKWebViewConfiguration()
      configuration.setURLSchemeHandler(AssetScheme(page: Self.page), forURLScheme: "otelasset")
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      window.isHidden = false
      let webView = WKWebView(frame: window.bounds, configuration: configuration)
      window.addSubview(webView)
      defer { window.isHidden = true }
      bridge.attach(webView, id: 83, privacy: nil)
      webView.load(URLRequest(url: URL(string: "otelasset://store/page?t=PAGEQTOK#PAGEFRAGTOK")!))
      let state = { "\(batches) batches, \(wire.utf8.count) bytes, loading \(webView.isLoading), url \(webView.url?.path ?? "nil")" }
      guard runUntil({ wire.contains("otel.asset") }) else {
        XCTFail("no snapshot and asset within 20 s: \(state())")
        return nil
      }
      var scriptError: String?
      webView.evaluateJavaScript(Self.mutate) { _, error in
        scriptError = error.map { String(describing: $0).replacingOccurrences(of: "\n", with: " ") } ?? ""
      }
      guard runUntil({ scriptError != nil && done(wire) }) else {
        XCTFail("no mutations within 20 s: script error \(scriptError ?? "pending"), \(state())")
        return nil
      }
      XCTAssertEqual(scriptError, "")
      return wire
    }

    private func runUntil(_ condition: () -> Bool) -> Bool {
      let deadline = Date().addingTimeInterval(20)
      while !condition(), Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
      }
      return condition()
    }

    @available(*, deprecated)
    func testTheWalkRecordsAWebViewWithTheDefaultConfigAndWithCaptureTurnedOff() throws {
      for config in [SessionReplayConfig(), SessionReplayConfig(capturesWebViews: false)] {
        let source = UIKitCaptureSource(config: config, touches: { _ in }, clicks: { _ in })
        var wire = ""
        source.webViews.onBatch = { wire += $0.events }
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(AssetScheme(page: Self.page), forURLScheme: "otelasset")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.isHidden = false
        defer { window.isHidden = true }
        let webView = WKWebView(frame: window.bounds, configuration: configuration)
        window.addSubview(webView)
        webView.load(URLRequest(url: URL(string: "otelasset://store/page")!))
        _ = source.capture(windows: [window], bounds: window.bounds, scale: 3)

        XCTAssertTrue(runUntil { wire.contains(#""type":2"#) }, "no full snapshot within 20 s")
        XCTAssertFalse(wire.contains("TEXTTOK"))
      }
    }

    func testMaskedTextKeepsEveryTokenInAttributesAndUrlsOffTheWire() throws {
      let wire = try XCTUnwrap(record(text: .all) { $0.contains("/later") && $0.contains("/r.png") })

      for token in Self.tokens { XCTAssertFalse(wire.contains(token), "\(token) reached the wire") }
      XCTAssertTrue(wire.contains("otelasset://store/page"))
      XCTAssertTrue(wire.contains(#"["pic.png","#))
      XCTAssertTrue(wire.contains("#icon"))
      XCTAssertTrue(wire.contains("width=device-width"))
    }

    func testUnmaskedTextSendsAttributesAndUrlsWhole() throws {
      let wire = try XCTUnwrap(record(text: .none) { $0.contains("MUTHREFTOK") && $0.contains("RULEQTOK") })

      for token in ["PAGEQTOK", "HREFQTOK", "ALTTOK", "TITLETOK", "CSSQTOK", "STYLEQTOK", "ASSETQTOK", "TEXTTOK", "MUTALTTOK"] {
        XCTAssertTrue(wire.contains(token), "\(token) is missing")
      }
    }
  }
#endif
