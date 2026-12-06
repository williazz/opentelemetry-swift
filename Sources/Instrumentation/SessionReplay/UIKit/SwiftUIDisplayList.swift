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

    /// A read in progress: the item lists entered so far, innermost last.
    private final class Read {
      let updater: AnyObject
      let renderTime: String
      var lists: [(items: [Any], next: Int, origin: CGPoint)]
      var runs: [TextRun] = []
      var remainingItems: Int

      init(updater: AnyObject, renderTime: String, items: [Any], maximumItems: Int) {
        self.updater = updater
        self.renderTime = renderTime
        lists = [(items, 0, .zero)]
        remainingItems = maximumItems
      }
    }

    /// One host waiting to be read, and how far its read has come.
    private final class Job {
      weak var host: UIView?
      let key: ObjectIdentifier
      var updater: AnyObject?
      var renderTime: String?
      var read: Read?

      init(host: UIView) {
        self.host = host
        key = ObjectIdentifier(host)
      }
    }

    /// A reflection step's stage and the type it reflects.
    private struct StepKind: Hashable {
      let stage: Int
      let type: ObjectIdentifier
    }

    /// Main-thread work done outside walks since it was last taken.
    struct DeferredWork: Equatable {
      var micros = 0
      var slowestMicros = 0
      var turns = 0
    }

    private static var entries: [ObjectIdentifier: Entry] = [:]
    private static var rendererPathIndex: [ObjectIdentifier: Int] = [:]
    private static var stringPaths: [ObjectIdentifier: [String]] = [:]
    private static let knownStringPaths = [["text", "storage"], ["text", "string"]]
    private static var jobs: [Job] = []
    private static var queued: Set<ObjectIdentifier> = []
    private static var readerScheduled = false
    /// Reflection steps, by stage and type, last seen to take under `lightStepLimit`.
    private static var lightSteps: Set<StepKind> = []
    private static let lightStepLimit: CFTimeInterval = 0.001
    private static var deferredWork = DeferredWork()
    private static let readerDelay: TimeInterval = 0.02
    static var readerTurnBudget: TimeInterval = 0.004
    /// Called after a reader turn in which some host's runs changed, so a walk can pick them up.
    static var onRunsChanged: (@MainActor () -> Void)?

    /// Returns and clears the main-thread work done in reader turns.
    static func takeDeferredWork() -> DeferredWork {
      defer { deferredWork = DeferredWork() }
      return deferredWork
    }

    /// The text runs last read from the host's display list in paint order, or `nil` before the
    /// first read finishes or when the host can't be read. Queues the host to be read again.
    ///
    /// Reading never happens in the caller's turn. Reflection is slow and can't be split below
    /// one call: a type's first reflection resolves runtime metadata in up to 16 ms, and a large
    /// display list takes tens of milliseconds. Reads run in later main-queue turns of about
    /// `readerTurnBudget` each, one reflection step at a time, and the reader calls
    /// `onRunsChanged` when they change what a host shows.
    static func textRuns(in host: UIView) -> [TextRun]? {
      let key = ObjectIdentifier(host)
      if queued.insert(key).inserted {
        jobs.append(Job(host: host))
        scheduleReader()
      }
      return entries[key].flatMap { $0.host === host ? $0.runs : nil }
    }

    private static func scheduleReader() {
      guard !readerScheduled else { return }
      readerScheduled = true
      DispatchQueue.main.asyncAfter(deadline: .now() + readerDelay) {
        MainActor.assumeIsolated {
          let start = CACurrentMediaTime()
          readerScheduled = false
          let changed = readTurn(until: start + readerTurnBudget)
          let micros = Int(((CACurrentMediaTime() - start) * 1_000_000).rounded())
          deferredWork.micros += micros
          deferredWork.slowestMicros = max(deferredWork.slowestMicros, micros)
          deferredWork.turns += 1
          if !jobs.isEmpty { scheduleReader() }
          if changed { onRunsChanged?() }
        }
      }
    }

    /// Takes reflection steps until `deadline` passes after at least one. A step not yet seen to be
    /// light, such as a type's first reflection, only ever starts a turn. Returns whether a host's
    /// runs changed.
    private static func readTurn(until deadline: CFTimeInterval) -> Bool {
      var changed = false
      var stepped = false
      while let job = jobs.first {
        let kind = stepKind(of: job)
        if stepped, CACurrentMediaTime() >= deadline || kind.map({ !lightSteps.contains($0) }) == true { break }
        stepped = true
        let start = CACurrentMediaTime()
        let result = step(job, until: deadline)
        if let kind {
          if CACurrentMediaTime() - start < lightStepLimit { lightSteps.insert(kind) } else { lightSteps.remove(kind) }
        }
        guard let finished = result else { continue }
        jobs.removeFirst()
        queued.remove(job.key)
        changed = changed || finished
      }
      return changed
    }

    /// The stage and type of the job's next step, or `nil` for reading items, whose cost the
    /// deadline bounds.
    private static func stepKind(of job: Job) -> StepKind? {
      guard job.read == nil, let host = job.host else { return nil }
      guard let updater = job.updater else { return StepKind(stage: 0, type: ObjectIdentifier(type(of: host))) }
      return StepKind(stage: job.renderTime == nil ? 1 : 2, type: ObjectIdentifier(type(of: updater)))
    }

    /// Takes one step of a job: find the updater, read its render time, open its display list, or
    /// read items until `deadline`. Returns `nil` while the job has steps left, else whether the
    /// host's runs changed.
    private static func step(_ job: Job, until deadline: CFTimeInterval) -> Bool? {
      guard let host = job.host else { return false }
      let cached = entries[job.key].flatMap { $0.host === host ? $0 : nil }
      if let read = job.read {
        guard advance(read, until: deadline) else { return nil }
        return store(read, for: host, replacing: cached)
      }
      guard let updater = job.updater else {
        guard let found = cached?.updater ?? Self.updater(of: host) else { return false }
        job.updater = found
        return nil
      }
      guard let renderTime = job.renderTime else {
        guard let found = child(updater, "lastTime").map({ String(describing: $0) }) else { return false }
        if let cached, cached.updater === updater, cached.renderTime == found { return false }
        job.renderTime = found
        return nil
      }
      guard let list = child(updater, "lastList"), let items = child(list, "items") else { return false }
      job.read = Read(updater: updater, renderTime: renderTime, items: elements(of: items), maximumItems: maximumItems)
      return nil
    }

    private static func store(_ read: Read, for host: UIView, replacing previous: Entry?) -> Bool {
      if entries.count >= maximumCachedHosts { entries = entries.filter { $0.value.host != nil } }
      if entries.count >= maximumCachedHosts { entries.removeAll() }
      entries[ObjectIdentifier(host)] = Entry(host: host, updater: read.updater, renderTime: read.renderTime, runs: read.runs)
      guard let previous, previous.runs.count == read.runs.count else { return true }
      return zip(previous.runs, read.runs).contains { $0.frame != $1.frame || !$0.text.isEqual(to: $1.text) }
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
#endif
