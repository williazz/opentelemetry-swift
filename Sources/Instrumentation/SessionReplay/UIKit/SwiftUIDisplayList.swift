/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import UIKit

  /// Reads the text a SwiftUI hosting view last drew, from its renderer's display list.
  ///
  /// SwiftUI draws `Text` into layer contents, so the layer tree carries no string. The hosting
  /// view keeps the display list it last rendered, whose text items hold the resolved
  /// `NSAttributedString` and its frame. None of this is public API: the reader reaches it by
  /// reflection along the paths SwiftUI has used since iOS 17, and returns `nil` when the shape
  /// differs, so a future SwiftUI degrades replay to text bars instead of failing.
  @MainActor
  enum SwiftUIDisplayList {
    struct TextRun {
      /// In the hosting view's coordinates.
      let frame: CGRect
      let text: NSAttributedString
    }

    private static let rendererPaths = [["_base", "viewGraph", "renderer"], ["_base", "renderer"], ["renderer"]]
    private static let maximumItems = 4000
    private static let maximumCachedHosts = 512

    /// The runs last read from a host, valid while its view updater's last render time is unchanged.
    private final class Entry {
      weak var host: UIView?
      weak var updater: AnyObject?
      let renderTime: String
      let runs: [TextRun]

      init(host: UIView, updater: AnyObject, renderTime: String, runs: [TextRun]) {
        self.host = host
        self.updater = updater
        self.renderTime = renderTime
        self.runs = runs
      }
    }

    private static var entries: [ObjectIdentifier: Entry] = [:]
    private static var rendererPathIndex: [ObjectIdentifier: Int] = [:]
    private static var stringPaths: [ObjectIdentifier: [String]] = [:]

    /// The text runs of the host's last display list in paint order, or `nil` when it can't be read.
    static func textRuns(in host: UIView) -> [TextRun]? {
      let key = ObjectIdentifier(host)
      let prof = ReplayWalkProfiler.shared
      var t0 = CACurrentMediaTime()
      func lap(_ name: String) { let t = CACurrentMediaTime(); prof?.span(name, ms: (t - t0) * 1000); t0 = t }
      let cached = entries[key].flatMap { $0.host === host ? $0 : nil }
      let foundUpdater = cached?.updater ?? updater(of: host)
      lap(cached == nil ? "dl:updaterLookup" : "dl:updaterCached")
      guard let updater = foundUpdater,
            let renderTime = child(updater, "lastTime").map({ String(describing: $0) }) else { return nil }
      lap("dl:lastTime")
      if let cached, cached.updater === updater, cached.renderTime == renderTime { prof?.span("dl:hit", ms: 0); return cached.runs }
      guard let list = child(updater, "lastList"), child(list, "items") != nil else { return nil }
      lap("dl:lastList")
      var runs: [TextRun] = []
      var budget = maximumItems
      collect(list, origin: .zero, depth: 0, budget: &budget, into: &runs)
      lap("dl:collect")
      prof?.span("dl:items", ms: Double(maximumItems - budget))
      prof?.span("dl:runs", ms: Double(runs.count))
      if entries.count >= maximumCachedHosts { entries = entries.filter { $0.value.host != nil } }
      if entries.count >= maximumCachedHosts { entries.removeAll() }
      entries[key] = Entry(host: host, updater: updater, renderTime: renderTime, runs: runs)
      return runs
    }

    private static func updater(of host: UIView) -> AnyObject? {
      let hostType = ObjectIdentifier(type(of: host))
      let order = rendererPathIndex[hostType].map { known in [known] + rendererPaths.indices.filter { $0 != known } }
      for index in order ?? Array(rendererPaths.indices) {
        guard let renderer = descend(host, rendererPaths[index]), let updater = child(renderer, "renderer"),
              Mirror(reflecting: updater).displayStyle == .class else { continue }
        rendererPathIndex[hostType] = index
        return updater as AnyObject
      }
      return nil
    }

    private static func collect(_ list: Any, origin: CGPoint, depth: Int, budget: inout Int, into runs: inout [TextRun]) {
      guard depth < 32, let items = child(list, "items") else { return }
      for item in Mirror(reflecting: items).children {
        budget -= 1
        guard budget > 0 else { return }
        guard let frame = child(item.value, "frame") as? CGRect,
              let value = child(item.value, "value"),
              let payload = Mirror(reflecting: value).children.first else { continue }
        let placed = frame.offsetBy(dx: origin.x, dy: origin.y)
        ReplayWalkProfiler.shared?.span("dl:kind:" + (payload.label ?? "?"), ms: 0)
        switch payload.label {
        case "effect":
          let parts = Array(Mirror(reflecting: payload.value).children)
          guard parts.count == 2 else { continue }
          collect(parts[1].value, origin: placed.origin, depth: depth + 1, budget: &budget, into: &runs)
        case "content":
          guard let content = child(payload.value, "value"),
                let kind = Mirror(reflecting: content).children.first,
                let first = Mirror(reflecting: kind.value).children.first?.value else { continue }
          let ts = CACurrentMediaTime()
          if kind.label == "text", let text = attributedString(in: first), text.length > 0 {
            runs.append(TextRun(frame: placed, text: text))
            ReplayWalkProfiler.shared?.span("dl:attr", ms: (CACurrentMediaTime() - ts) * 1000)
          } else if kind.label == "drawing", let drawing = first as? NSObject, let text = RenderBoxText.text(of: drawing) {
            runs.append(TextRun(frame: placed, text: text))
            ReplayWalkProfiler.shared?.span("dl:renderbox", ms: (CACurrentMediaTime() - ts) * 1000)
          } else {
            ReplayWalkProfiler.shared?.span("dl:content:" + (kind.label ?? "?"), ms: (CACurrentMediaTime() - ts) * 1000)
          }
        default:
          continue
        }
      }
    }

    /// The attributed string under a text content view: `text.storage` before iOS 27, `text.string`
    /// since. The path is found once per content type and then followed directly, because
    /// reflecting a content view's other fields, its layout caches among them, costs milliseconds.
    private static func attributedString(in value: Any) -> NSAttributedString? {
      if let string = value as? NSAttributedString { return string }
      let valueType = ObjectIdentifier(type(of: value))
      if let path = stringPaths[valueType], let string = descend(value, path) as? NSAttributedString { return string }
      guard let path = stringPath(in: value) else { return nil }
      stringPaths[valueType] = path
      ReplayWalkProfiler.shared?.span("dl:path:" + String(describing: type(of: value)).prefix(40) + ":" + path.joined(separator: "."), ms: 0)
      return descend(value, path) as? NSAttributedString
    }

    /// The labels leading to the shallowest attributed string within three levels, searched breadth
    /// first and without entering collections.
    private static func stringPath(in root: Any) -> [String]? {
      var level: [(value: Any, path: [String])] = [(root, [])]
      for _ in 0 ..< 3 {
        var next: [(value: Any, path: [String])] = []
        for (value, path) in level {
          var mirror: Mirror? = Mirror(reflecting: value)
          while let current = mirror {
            for element in current.children {
              guard let label = element.label, label != "cache", let found = unwrap(element.value) else { continue }
              if found is NSAttributedString { return path + [label] }
              switch Mirror(reflecting: found).displayStyle {
              case .collection?, .dictionary?, .set?: continue
              default: next.append((found, path + [label]))
              }
            }
            mirror = current.superclassMirror
          }
        }
        level = next
      }
      return nil
    }

    static func descend(_ value: Any, _ path: [String]) -> Any? {
      path.reduce(Optional(value)) { current, label in current.flatMap { child($0, label) } }
    }

    static func child(_ value: Any, _ label: String) -> Any? {
      var mirror: Mirror? = Mirror(reflecting: value)
      while let current = mirror {
        if let found = current.children.first(where: { $0.label == label }) { return unwrap(found.value) }
        mirror = current.superclassMirror
      }
      return nil
    }

    private static func unwrap(_ value: Any) -> Any? {
      let mirror = Mirror(reflecting: value)
      guard mirror.displayStyle == .optional else { return value }
      return mirror.children.first.flatMap { unwrap($0.value) }
    }
  }

  /// Text SwiftUI rasterizes through RenderBox, such as text under a vibrancy filter, read from the
  /// glyph names in the drawing's debug description. Results are cached per drawing object, which
  /// SwiftUI keeps while the content is unchanged.
  @MainActor
  enum RenderBoxText {
    private static var cache: [ObjectIdentifier: (drawing: NSObject, text: NSAttributedString?)] = [:]
    private static let cacheLimit = 256

    static func text(of drawing: NSObject) -> NSAttributedString? {
      let key = ObjectIdentifier(drawing)
      if let hit = cache[key], hit.drawing === drawing { return hit.text }
      guard NSStringFromClass(type(of: drawing)).hasSuffix("DisplayListContents") else { return nil }
      let text = parse(drawing.debugDescription)
      if cache.count >= cacheLimit { cache.removeAll(keepingCapacity: true) }
      cache[key] = (drawing, text)
      return text
    }

    private static func parse(_ description: String) -> NSAttributedString? {
      guard let glyphs = RenderBoxGlyphText(debugDescription: description) else { return nil }
      let size = CGFloat(glyphs.fontSize)
      return NSAttributedString(string: glyphs.text,
                                attributes: [.font: glyphs.isBold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)])
    }
  }
#endif
