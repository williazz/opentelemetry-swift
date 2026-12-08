/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import UIKit

  /// Reads the text and images a SwiftUI hosting view last drew, from its renderer's display list.
  ///
  /// SwiftUI draws `Text` into layer contents and `Image` through proxy layer contents, so the layer
  /// tree carries no string and no readable image. The hosting view keeps the display list it last
  /// rendered, whose text items hold the resolved `NSAttributedString` and whose image items hold
  /// the `CGImage`, each with its frame, under the effects that place and fade it. None of this is
  /// public API: the reader reaches it by reflection along the paths SwiftUI has used since iOS 17,
  /// and returns `nil` when the shape differs, so a future SwiftUI degrades replay to text bars
  /// instead of failing.
  @MainActor
  enum SwiftUIDisplayList {
    struct Run {
      enum Content {
        case text(NSAttributedString)
        /// A template image carries the colour SwiftUI fills it with.
        case image(CGImage, tint: UIColor?)
        /// The tint of a Liquid Glass effect, drawn over the glass's untinted material.
        case glassTint(UIColor, cornerRadius: CGFloat)
        /// A hairline filled with one colour, such as a `Divider`.
        case fill(UIColor)
      }

      /// In the hosting view's coordinates as the display list placed it, which misses the scroll
      /// position of any UIKit view the run is drawn inside.
      let frame: CGRect
      let content: Content
      /// The product of the opacity effects around the run, such as a fading transition's.
      let opacity: Double
      /// Stable while the view that drew the run keeps its display list identity: the identity
      /// and the run's order among that identity's runs. Pages that replace each other get new
      /// identities, so their runs never share a key.
      let key: Int64
      /// The innermost UIKit view the run's group is laid out in, such as the `UIScrollView` of a
      /// SwiftUI `ScrollView`, and the run's frame in that view's coordinates. The display list
      /// carries no scroll position: UIKit applies it, insets included.
      let container: Weak<UIView>?
      let frameInContainer: CGRect

      init(frame: CGRect, content: Content, opacity: Double = 1, key: Int64 = 0, container: UIView? = nil,
           frameInContainer: CGRect = .zero) {
        self.frame = frame
        self.content = content
        self.opacity = opacity
        self.key = key
        self.container = container.map(Weak.init)
        self.frameInContainer = frameInContainer
      }

      var text: NSAttributedString? {
        if case let .text(text) = content { return text }
        return nil
      }

      /// The run's frame in `host`'s coordinates now: through its container when the container is
      /// still in `host`, otherwise as placed.
      @MainActor
      func frame(in host: UIView) -> CGRect {
        guard let view = container?.value, view.isDescendant(of: host) else { return frame }
        return view.convert(frameInContainer, to: host)
      }
    }

    private static let rendererPaths = [["_base", "viewGraph", "renderer"], ["_base", "renderer"], ["renderer"]]
    private static let maximumItems = 4000
    private static let maximumCachedHosts = 512

    /// The runs last read from a host, valid while its view updater's last render time is unchanged.
    private final class Entry {
      weak var host: UIView?
      weak var updater: AnyObject?
      let renderTime: String
      let runs: [Run]

      init(host: UIView, updater: AnyObject, renderTime: String, runs: [Run]) {
        self.host = host
        self.updater = updater
        self.renderTime = renderTime
        self.runs = runs
      }
    }

    /// An item list being read, with what its enclosing effects give its items.
    private struct ItemList {
      let items: [Any]
      var next = 0
      let origin: CGPoint
      let container: UIView?
      let containerOrigin: CGPoint
      let opacity: Double
      let identity: UInt32
    }

    /// A read in progress: the item lists entered so far, innermost last.
    private final class Read {
      weak var host: UIView?
      let updater: AnyObject
      let renderTime: String
      var lists: [ItemList]
      var runs: [Run] = []
      var runsPerIdentity: [UInt32: Int64] = [:]
      var remainingItems: Int

      init(host: UIView, updater: AnyObject, renderTime: String, items: [Any], maximumItems: Int) {
        self.host = host
        self.updater = updater
        self.renderTime = renderTime
        lists = [ItemList(items: items, origin: .zero, container: nil, containerOrigin: .zero, opacity: 1, identity: 0)]
        remainingItems = maximumItems
      }

      func key(for identity: UInt32) -> Int64 {
        let order = runsPerIdentity[identity, default: 0]
        runsPerIdentity[identity] = order + 1
        return Int64(identity) << 8 | min(order, 0xFF)
      }
    }

    private static var entries: [ObjectIdentifier: Entry] = [:]
    private static var reads: [ObjectIdentifier: Read] = [:]
    private static var rendererPathIndex: [ObjectIdentifier: Int] = [:]
    private static var stringPaths: [ObjectIdentifier: [String]] = [:]
    private nonisolated(unsafe) static var unreadKinds = Set<String>()

    private static let knownStringPaths = [["text", "storage"], ["text", "string"]]

    /// The text and image runs of the host's last display list in paint order, or `nil` when it can't be read.
    ///
    /// Reflecting a display list costs tens of milliseconds on a large or newly seen SwiftUI view,
    /// so a read spends at most `budget` seconds, less what it takes, and resumes on the next call.
    /// Until it completes, the host's previous runs stand in, or the runs read so far.
    static func runs(in host: UIView, budget: inout TimeInterval) -> [Run]? {
      let start = CACurrentMediaTime()
      defer { budget -= CACurrentMediaTime() - start }
      let key = ObjectIdentifier(host)
      let cached = entries[key].flatMap { $0.host === host ? $0 : nil }
      let pending = reads[key].flatMap { $0.host === host ? $0 : nil }
      guard budget > 0 else { return cached?.runs ?? pending?.runs }
      let read: Read
      if let pending {
        read = pending
      } else {
        guard let updater = cached?.updater ?? updater(of: host),
              let renderTime = child(updater, "lastTime").map({ String(describing: $0) }) else { return nil }
        if let cached, cached.updater === updater, cached.renderTime == renderTime { return cached.runs }
        guard let list = child(updater, "lastList"), let items = child(list, "items") else { return nil }
        read = Read(host: host, updater: updater, renderTime: renderTime, items: elements(of: items), maximumItems: maximumItems)
      }
      guard advance(read, until: start + budget) else {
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
        visit(list.items[list.next], in: list, read: read)
        progressed = true
      }
      return true
    }

    private static func visit(_ item: Any, in list: ItemList, read: Read) {
      guard let frame = child(item, "frame") as? CGRect,
            let value = child(item, "value"),
            let payload = Mirror(reflecting: value).children.first else { return }
      let placed = frame.offsetBy(dx: list.origin.x, dy: list.origin.y)
      let inContainer = frame.offsetBy(dx: list.containerOrigin.x, dy: list.containerOrigin.y)
      let ownIdentity = child(item, "identity").flatMap { child($0, "value") as? UInt32 } ?? 0
      let identity = ownIdentity != 0 ? ownIdentity : list.identity
      switch payload.label {
      case "effect":
        let parts = Array(Mirror(reflecting: payload.value).children)
        guard parts.count == 2, read.lists.count < 32, let items = child(parts[1].value, "items") else { return }
        let opacity = list.opacity * (effectOpacity(parts[0].value) ?? 1)
        guard opacity > 0.005 else { return }
        if let (tint, radius) = glassTint(of: parts[0].value) {
          read.runs.append(Run(frame: placed, content: .glassTint(tint, cornerRadius: radius), opacity: opacity,
                               key: read.key(for: identity), container: list.container, frameInContainer: inContainer))
        }
        if let view = platformView(of: parts[0].value) {
          read.lists.append(ItemList(items: elements(of: items), origin: placed.origin, container: view, containerOrigin: .zero,
                                 opacity: opacity, identity: identity))
        } else {
          read.lists.append(ItemList(items: elements(of: items), origin: placed.origin, container: list.container,
                                 containerOrigin: inContainer.origin, opacity: opacity, identity: identity))
        }
      case "content":
        guard let content = child(payload.value, "value"),
              let kind = Mirror(reflecting: content).children.first,
              let first = Mirror(reflecting: kind.value).children.first?.value else { return }
        let run: Run.Content
        if kind.label == "text", let text = attributedString(in: first), text.length > 0 {
          run = .text(text)
        } else if kind.label == "drawing", let drawing = first as? NSObject, let text = RenderBoxText.text(of: drawing) {
          run = .text(text)
        } else if kind.label == "image", let image = unwrap(kind.value).flatMap(graphicsImage) {
          run = image
        } else if kind.label == "color", isHairline(frame), let color = color(from: String(describing: kind.value)) {
          run = .fill(color)
        } else if kind.label == "shape", isHairline(frame), let paint = Mirror(reflecting: kind.value).children.dropFirst().first?.value,
                  let color = resolvedColor(in: paint) {
          run = .fill(color)
        } else {
          if unreadKinds.insert(kind.label ?? "?").inserted {
            ReplayTrace.shared?.note("dlKind", frame.width, frame.height, kind.label ?? "?")
          }
          return
        }
        read.runs.append(Run(frame: placed, content: run, opacity: list.opacity, key: read.key(for: identity),
                             container: list.container, frameInContainer: inContainer))
      default:
        return
      }
    }

    /// An opacity effect's value, such as the one an `.opacity` transition animates.
    private static func effectOpacity(_ effect: Any) -> Double? {
      guard let kind = Mirror(reflecting: effect).children.first, kind.label == "opacity",
            let value = unwrap(kind.value) else { return nil }
      switch value {
      case let value as Float: return Double(value)
      case let value as Double: return value
      case let value as CGFloat: return Double(value)
      default: return nil
      }
    }

    /// A `GraphicsImage` backed by a bitmap, with the colour a template image is filled with.
    private static func graphicsImage(_ value: Any) -> Run.Content? {
      guard let contents = child(value, "contents"), let bitmap = Mirror(reflecting: contents).children.first,
            bitmap.label == "cgImage", CFGetTypeID(bitmap.value as CFTypeRef) == CGImage.typeID else { return nil }
      let image = bitmap.value as! CGImage
      return .image(image, tint: child(value, "maskColor").flatMap { color(from: String(describing: $0)) })
    }

    /// Only hairlines, such as dividers, become fills: runs paint above the host's layers, where a larger
    /// fill could cover them.
    static func isHairline(_ frame: CGRect) -> Bool {
      min(frame.width, frame.height) <= 2 && max(frame.width, frame.height) > 2
    }

    /// The `Color.Resolved` a shape's paint wraps, found within a few levels of its reflection.
    private static func resolvedColor(in paint: Any, depth: Int = 0) -> UIColor? {
      if String(describing: type(of: paint)) == "Resolved", let color = color(from: String(describing: paint)) { return color }
      guard depth < 3 else { return nil }
      var mirror: Mirror? = Mirror(reflecting: paint)
      while let current = mirror {
        for child in current.children {
          if let color = resolvedColor(in: child.value, depth: depth + 1) { return color }
        }
        mirror = current.superclassMirror
      }
      return nil
    }

    /// Parses the `#RRGGBBAA` a resolved SwiftUI colour describes itself with.
    static func color(from description: String) -> UIColor? {
      guard let hash = description.firstIndex(of: "#") else { return nil }
      let hex = description[description.index(after: hash)...].prefix(8)
      guard hex.count == 8, let value = UInt32(hex, radix: 16) else { return nil }
      return UIColor(red: CGFloat(value >> 24 & 0xFF) / 255, green: CGFloat(value >> 16 & 0xFF) / 255,
                     blue: CGFloat(value >> 8 & 0xFF) / 255, alpha: CGFloat(value & 0xFF) / 255)
    }

    /// The tint and corner radius of a `platformGroup` effect that draws tinted Liquid Glass.
    private static func glassTint(of effect: Any) -> (UIColor, CGFloat)? {
      guard let group = Mirror(reflecting: effect).children.first, group.label == "platformGroup",
            let representable = child(group.value, "representable"),
            let tint = descend(representable, ["uiGlass", "tint"]) as? UIColor else { return nil }
      let radius = descend(representable, ["cornerRadii", "topLeft"]) as? CGFloat ?? 0
      return (tint, radius)
    }

    /// The UIKit view a `platformGroup` effect lays its items out in. For a `ScrollView` the group's
    /// view holds a `UIScrollView`, and the items are in that scroll view's content coordinates.
    private static func platformView(of effect: Any) -> UIView? {
      guard let group = Mirror(reflecting: effect).children.first, group.label == "platformGroup",
            let view = group.value as? UIView else { return nil }
      return view.subviews.first { $0 is UIScrollView } ?? view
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
#endif
