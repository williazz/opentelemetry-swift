/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  @_spi(Reflection) import Swift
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

    /// A read in progress: the item lists entered so far, innermost last.
    private final class Read {
      weak var host: UIView?
      let updater: AnyObject
      let renderTime: String
      var lists: [(items: [Any], next: Int, origin: CGPoint)]
      var runs: [TextRun] = []
      var remainingItems: Int

      init(host: UIView, updater: AnyObject, renderTime: String, items: [Any], maximumItems: Int) {
        self.host = host
        self.updater = updater
        self.renderTime = renderTime
        lists = [(items, 0, .zero)]
        remainingItems = maximumItems
      }
    }

    private static var entries: [ObjectIdentifier: Entry] = [:]
    private static var reads: [ObjectIdentifier: Read] = [:]
    private static var rendererPathIndex: [ObjectIdentifier: Int] = [:]
    private static var stringPaths: [ObjectIdentifier: [String]] = [:]
    private static let knownStringPaths = [["text", "storage"], ["text", "string"]]

    /// The text runs of the host's last display list in paint order, or `nil` when it can't be read.
    ///
    /// Reflecting a display list costs tens of milliseconds on a large or newly seen SwiftUI view,
    /// so a read spends at most `budget` seconds, less what it takes, and resumes on the next call.
    /// Until it completes, the host's previous runs stand in, or the runs read so far.
    static func textRuns(in host: UIView, budget: inout TimeInterval) -> [TextRun]? {
      let start = CACurrentMediaTime()
      defer { budget -= CACurrentMediaTime() - start }
      let prof = ReplayWalkProfiler.shared
      var t0 = start
      func lap(_ name: String) { let t = CACurrentMediaTime(); prof?.span(name, ms: (t - t0) * 1000); t0 = t }
      let key = ObjectIdentifier(host)
      let cached = entries[key].flatMap { $0.host === host ? $0 : nil }
      let pending = reads[key].flatMap { $0.host === host ? $0 : nil }
      guard budget > 0 else { prof?.span("dl:skipped", ms: 0); return cached?.runs ?? pending?.runs }
      let read: Read
      if let pending {
        read = pending
      } else {
        guard cached != nil || ReflectionWarmup.isWarm(type(of: host)) else { prof?.span("dl:warming", ms: 0); return nil }
        let found = cached?.updater ?? updater(of: host)
        lap(cached == nil ? "dl:updaterLookup" : "dl:updaterCached")
        guard let updater = found, ReflectionWarmup.isWarm(type(of: updater)),
              let renderTime = child(updater, "lastTime").map({ String(describing: $0) }) else { return nil }
        lap("dl:lastTime")
        if let cached, cached.updater === updater, cached.renderTime == renderTime { return cached.runs }
        guard let list = child(updater, "lastList"), let items = child(list, "items") else { return nil }
        lap("dl:lastList")
        read = Read(host: host, updater: updater, renderTime: renderTime, items: elements(of: items), maximumItems: maximumItems)
      }
      let done = advance(read, until: start + budget)
      lap(pending == nil ? "dl:advanceNew" : "dl:advanceResume")
      guard done else {
        if reads.count >= maximumCachedHosts { reads = reads.filter { $0.value.host != nil } }
        reads[key] = read
        return cached?.runs ?? read.runs
      }
      reads[key] = nil
      if entries.count >= maximumCachedHosts { entries = entries.filter { $0.value.host != nil } }
      if entries.count >= maximumCachedHosts { entries.removeAll() }
      entries[key] = Entry(host: host, updater: read.updater, renderTime: read.renderTime, runs: read.runs)
      return read.runs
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

    /// Reads items until the list is done, returning `true`, or until `deadline` passes after at
    /// least one item, returning `false`.
    private static func advance(_ read: Read, until deadline: CFTimeInterval) -> Bool {
      var progressed = false
      while let list = read.lists.last {
        guard list.next < list.items.count, read.remainingItems > 0 else {
          read.lists.removeLast()
          continue
        }
        if progressed, CACurrentMediaTime() >= deadline { return false }
        read.lists[read.lists.count - 1].next += 1
        read.remainingItems -= 1
        visit(list.items[list.next], origin: list.origin, in: read)
        progressed = true
      }
      return true
    }

    private static func visit(_ item: Any, origin: CGPoint, in read: Read) {
      guard let frame = child(item, "frame") as? CGRect,
            let value = child(item, "value"),
            let payload = Mirror(reflecting: value).children.first else { return }
      let placed = frame.offsetBy(dx: origin.x, dy: origin.y)
      switch payload.label {
      case "effect":
        let parts = Array(Mirror(reflecting: payload.value).children)
        guard parts.count == 2, read.lists.count < 32, let items = child(parts[1].value, "items") else { return }
        read.lists.append((elements(of: items), 0, placed.origin))
      case "content":
        guard let content = child(payload.value, "value"),
              let kind = Mirror(reflecting: content).children.first,
              let first = Mirror(reflecting: kind.value).children.first?.value else { return }
        if kind.label == "text", let text = attributedString(in: first), text.length > 0 {
          read.runs.append(TextRun(frame: placed, text: text))
        } else if kind.label == "drawing", let drawing = first as? NSObject, let text = RenderBoxText.text(of: drawing) {
          read.runs.append(TextRun(frame: placed, text: text))
        }
      default:
        return
      }
    }

    private static func elements(of items: Any) -> [Any] {
      Mirror(reflecting: items).children.map(\.value)
    }

    /// The attributed string under a text content view: `text.storage` before iOS 27, `text.string`
    /// since. The path is found once per content type and then followed directly, because
    /// reflecting a content view's other fields, its layout caches among them, costs milliseconds.
    private static func attributedString(in value: Any) -> NSAttributedString? {
      if let string = value as? NSAttributedString { return string }
      let valueType = ObjectIdentifier(type(of: value))
      let learned = stringPaths[valueType]
      for path in (learned.map { [$0] } ?? []) + knownStringPaths.filter({ $0 != learned }) {
        guard let string = descend(value, path) as? NSAttributedString else { continue }
        stringPaths[valueType] = path
        return string
      }
      guard let path = stringPath(in: value) else { return nil }
      stringPaths[valueType] = path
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

  /// Resolves the reflection metadata of a hosting view type's fields, along the paths to its
  /// display list, off the main thread. The first reflection of a SwiftUI host type costs 10 to
  /// 20 ms on the main thread; once resolved, the runtime caches it and a read costs well under 1 ms.
  @MainActor
  enum ReflectionWarmup {
    private struct Metatype: @unchecked Sendable { let type: Any.Type }

    private nonisolated static let labels: Set<String> = ["_base", "viewGraph", "renderer"]
    /// `[.classType, .ignoreUnknown]` and `.ignoreUnknown`, by raw value because Swift 6 rejects the
    /// standard library's declarations of them as shared mutable state.
    private nonisolated static let classFields = _EachFieldOptions(rawValue: 0b11)
    private nonisolated static let valueFields = _EachFieldOptions(rawValue: 0b10)
    private static let queue = DispatchQueue(label: "io.opentelemetry.sessionreplay.reflection-warmup", qos: .utility)
    private static var warm: [ObjectIdentifier: Bool] = [:]

    /// Whether `type` is resolved; when it isn't, starts resolving it and returns `false`.
    static func isWarm(_ type: Any.Type) -> Bool {
      let key = ObjectIdentifier(type)
      if let isWarm = warm[key] { return isWarm }
      warm[key] = false
      let metatype = Metatype(type: type)
      queue.async {
        resolveFields(of: metatype.type, depth: 0)
        Task { @MainActor in warm[key] = true }
      }
      return false
    }

    private nonisolated static func resolveFields(of type: Any.Type, depth: Int) {
      guard depth < 4 else { return }
      _forEachField(of: type, options: type is AnyClass ? classFields : valueFields) { name, _, fieldType, _ in
        if labels.contains(String(cString: name)) { resolveFields(of: fieldType, depth: depth + 1) }
        return true
      }
    }
  }
#endif
