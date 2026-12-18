/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS) && canImport(WebKit)
  import CryptoKit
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
    <style>#fixtureBadge{opacity:.75}@font-face{font-family:X;src:url(https://example.test/f.woff?f=FONTQTOK)}</style></head>
    <body><p>TEXTTOK</p><a id="a" href="/next?q=HREFQTOK#HREFFRAGTOK">link</a> <a href="mailto:MAILTOK@example.com">mail</a>
    <a href="otelasset://outside.test/target">external</a><a id="away" href="/local">local</a>
    <button formaction="otelasset://store:9123/submit">submit</button>
    <section href="/north" action="/west" formaction="/home" src="/east" cite="/south">inert</section>
    <img id="i" alt="ALTTOK" src="pic.png?a=ASSETQTOK">
    <div title="TITLETOK" aria-label="ARIATOK" style="background:url('https://example.test/x.png?s=STYLEQTOK')">box</div>
    <form action="/palette/paint"><input placeholder="PLACEHOLDERTOK"><button value="VALUETOK">go</button></form>
    <svg width="10" height="10"><defs><g id="fixtureBadge"><rect width="5" height="5"/></g></defs><use href="#fixtureBadge"/></svg></body></html>
    """
    private static let mutate = """
    document.getElementById("a").href = "/later?m=MUTHREFTOK";
    document.getElementById("away").href = "https://store/changed";
    const section = document.querySelector("section");
    for (const key of ["href", "action", "formaction", "src", "cite"]) section.setAttribute(key, "/changed");
    section.setAttribute("height", "41");
    document.getElementById("i").alt = "MUTALTTOK";
    document.styleSheets[document.styleSheets.length - 1].insertRule(".r{background:url(/r.png?r=RULEQTOK)}", 0);
    document.querySelector("rect").setAttribute("width", "37");
    """

    private func record(text: ReplayPrivacy.TextMasking, until done: @escaping (String) -> Bool) -> String? {
      let config = SessionReplayConfig(privacy: ReplayPrivacy(text: text, images: .content))
      let bridge = ReplayWebViewBridge(config: config)
      var wire = ""
      var batches = 0
      bridge.onBatch = {
        if !wire.isEmpty {
          wire += ","
        }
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
      let wire = try XCTUnwrap(record(text: .all) { $0.contains(#""width":"37""#) })
      typealias Object = [String: Any]
      let batches = try XCTUnwrap(JSONSerialization.jsonObject(with: Data("[\(wire)]".utf8)) as? [[Object]])
      let events = batches.flatMap { $0 }
      func eventData(_ type: Int) -> [Object] {
        events.filter { $0["type"] as? Int == type }.compactMap { $0["data"] as? Object }
      }
      func descendants(_ node: Object) -> [Object] {
        [node] + (node["childNodes"] as? [Object] ?? []).flatMap(descendants)
      }
      let nodes = eventData(2).compactMap { $0["node"] as? Object }.flatMap(descendants)
      func attribute(_ name: String, of tag: String) -> String? {
        nodes.filter { $0["tagName"] as? String == tag }.compactMap { ($0["attributes"] as? Object)?[name] as? String }.first
      }

      for token in Self.tokens { XCTAssertFalse(wire.contains(token), "\(token) reached the wire") }
      XCTAssertTrue(eventData(4).contains { ($0["href"] as? String)?.hasSuffix("://store/****") == true }, "masked page path")
      XCTAssertTrue(attribute("action", of: "form")?.hasSuffix("/*******/*****") == true, "masked form path")
      let changes = eventData(3).flatMap { $0["attributes"] as? [Object] ?? [] }
      XCTAssertTrue(changes.contains { (($0["attributes"] as? Object)?["href"] as? String)?.hasSuffix("/*****") == true }, "masked link change")
      XCTAssertFalse(wire.contains("outside.test"), "off-origin link host")
      XCTAssertFalse(wire.contains("store:9123"), "off-origin form target port")
      XCTAssertFalse(wire.contains("https://store"), "changed off-origin link scheme")
      let section = try XCTUnwrap(nodes.first { $0["tagName"] as? String == "section" })
      let sectionID = try XCTUnwrap(section["id"] as? Int)
      let updates = changes.filter { $0["id"] as? Int == sectionID }.compactMap { $0["attributes"] as? Object }
      XCTAssertTrue(updates.contains { $0["height"] as? String == "41" })
      for name in ["href", "action", "formaction", "src", "cite"] {
        XCTAssertNil(attribute(name, of: "section"))
        XCTAssertTrue(updates.allSatisfy { $0[name] == nil })
      }

      let id = try XCTUnwrap(attribute("id", of: "g"))
      XCTAssertFalse(id.isEmpty)
      XCTAssertTrue(attribute("href", of: "use") == "#\(id)", "SVG reference matches its definition")
      let styles = nodes.compactMap { $0["textContent"] as? String } + nodes.compactMap { ($0["attributes"] as? Object)?["_cssText"] as? String }
      let selector = "#" + NSRegularExpression.escapedPattern(for: id) + #"\s*\{[^}]*\bopacity\s*:"#
      XCTAssertTrue(styles.contains { $0.range(of: selector, options: .regularExpression) != nil }, "stylesheet selects its definition")
      let css = (styles + [attribute("style", of: "div") ?? ""]).joined(separator: "\n")
      let cssURL = try NSRegularExpression(pattern: #"(?i)url\(\s*["']?([^)'"\s]*)"#)
      let references = cssURL.matches(in: css, range: NSRange(css.startIndex..., in: css)).compactMap {
        Range($0.range(at: 1), in: css).map { String(css[$0]) }
      }
      XCTAssertTrue(references.allSatisfy { $0.isEmpty || $0.hasPrefix("#") || $0.hasPrefix("otel-asset://replay/") }, "only playback CSS references")

      let image = try XCTUnwrap(attribute("src", of: "img").flatMap(URL.init(string:)))
      XCTAssertTrue(image.scheme == "otel-asset" && image.host == "replay" && image.path.count > 1, "opaque playback URL")
      let digest = SHA256.hash(data: AssetScheme.png).map { String(format: "%02x", $0) }.joined()
      let assets = eventData(5).filter { $0["tag"] as? String == "otel.asset" }.compactMap { $0["payload"] as? Object }
      XCTAssertTrue(assets.contains { asset in
        guard let origin = (asset["o"] as? String).flatMap(URL.init(string:)), let entries = asset["a"] as? [[String]] else { return false }
        return entries.contains { $0.count == 3 && URL(string: $0[0], relativeTo: origin)?.absoluteURL == image && $0[1] == digest && $0[2] == "image/png" }
      }, "image reference resolves to its PNG hash")
      for original in ["/page", "/next", "/later", "/palette", "/paint", "fixtureBadge", "pic.png", "f.woff", "x.png", "r.png"] {
        XCTAssertFalse(wire.contains(original), "original fixture reference on wire")
      }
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
