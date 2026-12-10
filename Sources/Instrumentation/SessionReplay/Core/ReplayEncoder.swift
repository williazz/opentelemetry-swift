/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Running totals of the capture work done on the main thread, carried on every record so a
/// reader can compute the cost of replay from the records alone.
public struct ReplayCaptureStats: Equatable, Sendable {
  /// View-tree walks since replay started in this process.
  public var walks: Int
  /// Main-thread time those walks took, in microseconds.
  public var mainThreadMicros: Int
  /// The longest single walk since the previous record, in microseconds.
  public var slowestWalkMicros: Int

  public init(walks: Int = 0, mainThreadMicros: Int = 0, slowestWalkMicros: Int = 0) {
    self.walks = walks
    self.mainThreadMicros = mainThreadMicros
    self.slowestWalkMicros = slowestWalkMicros
  }
}

/// Writes the `wireframe` format, version 1, as compact JSON with keys in a fixed order.
enum ReplayEncoder {
  static let version = 1

  static func snapshot(_ frame: ReplayFrame, stats: ReplayCaptureStats) -> String {
    var json = JSONWriter()
    json.open()
    json.key("v"); json.int(version)
    json.key("ts"); json.int(milliseconds(frame.timestamp))
    json.key("vp"); json.numbers([frame.viewport.width, frame.viewport.height, frame.viewport.scale])
    if let screen = frame.screen { json.key("scr"); json.string(screen) }
    json.key("wf")
    json.openArray()
    for wireframe in frame.wireframes { json.element(); write(wireframe, to: &json) }
    json.closeArray()
    write(animations: frame.animations, to: &json)
    if !frame.scrolls.isEmpty { write(scrolls: frame.scrolls, to: &json) }
    json.key("st"); json.numbers([Double(stats.walks), Double(stats.mainThreadMicros), Double(stats.slowestWalkMicros)])
    json.close()
    return json.output
  }

  static func mutation(_ mutation: WireframeMutation, timestamp: Date, screen: String??,
                       viewport: ReplayViewport?, touches: [ReplayTouch],
                       animations: [(range: ReplayRange, animation: ReplayAnimation)] = [],
                       scrolls: [(range: ReplayRange, scroll: ReplayScroll)]? = nil,
                       scrollSamples: [ReplayScrollSample] = [], stats: ReplayCaptureStats) -> String {
    var json = JSONWriter()
    json.open()
    json.key("v"); json.int(version)
    json.key("ts"); json.int(milliseconds(timestamp))
    if let viewport {
      json.key("vp"); json.numbers([viewport.width, viewport.height, viewport.scale])
    }
    if let screen {
      json.key("scr")
      if let screen { json.string(screen) } else { json.null() }
    }
    if !mutation.additions.isEmpty {
      json.key("add")
      json.openArray()
      for addition in mutation.additions {
        json.element()
        json.openArray()
        json.element()
        if let previousId = addition.previousId { json.int(previousId) } else { json.null() }
        json.element()
        write(addition.wireframe, to: &json)
        json.closeArray()
      }
      json.closeArray()
    }
    if !mutation.removals.isEmpty {
      json.key("rm")
      json.openArray()
      for id in mutation.removals { json.element(); json.int(id) }
      json.closeArray()
    }
    if !mutation.updates.isEmpty {
      json.key("up")
      json.openArray()
      for update in mutation.updates { json.element(); write(update, to: &json) }
      json.closeArray()
    }
    if !touches.isEmpty {
      json.key("tch")
      json.openArray()
      for touch in touches {
        json.element()
        json.numbers([Double(milliseconds(touch.timestamp)), Double(touch.phase.rawValue), touch.x.rounded(), touch.y.rounded()])
      }
      json.closeArray()
    }
    write(animations: animations, to: &json)
    if let scrolls { write(scrolls: scrolls, to: &json) }
    if !scrollSamples.isEmpty {
      json.key("ss")
      json.openArray()
      for sample in scrollSamples {
        json.element()
        json.openArray()
        json.element(); json.int(sample.containerId)
        json.element(); json.int(milliseconds(sample.timestamp))
        json.element(); json.number(sample.x)
        json.element(); json.number(sample.y)
        json.closeArray()
      }
      json.closeArray()
    }
    json.key("st"); json.numbers([Double(stats.walks), Double(stats.mainThreadMicros), Double(stats.slowestWalkMicros)])
    json.close()
    return json.output
  }

  /// `an`: `{id, n, kp, b, d, from, to, kf, kt, tf, sp, rc, ar, o}` per animation, `id` to `n` being
  /// the wireframes it moves.
  private static func write(animations: [(range: ReplayRange, animation: ReplayAnimation)], to json: inout JSONWriter) {
    guard !animations.isEmpty else { return }
    json.key("an")
    json.openArray()
    for (range, animation) in animations {
      json.element()
      json.open()
      json.key("id"); json.int(range.first)
      json.key("n"); json.int(range.last)
      json.key("kp"); json.string(animation.keyPath.rawValue)
      json.key("b"); json.int(milliseconds(animation.begin))
      json.key("d"); json.number(animation.duration * 1000, places: 0)
      if let from = animation.from { json.key("from"); json.numbers(from, places: 2) }
      if let to = animation.to { json.key("to"); json.numbers(to, places: 2) }
      if let keyframes = animation.keyframes {
        json.key("kf")
        json.openArray()
        for value in keyframes { json.element(); json.numbers(value, places: 2) }
        json.closeArray()
      }
      if let keyTimes = animation.keyTimes { json.key("kt"); json.numbers(keyTimes, places: 3) }
      if let timing = animation.timing { json.key("tf"); json.numbers(timing, places: 3) }
      if let spring = animation.spring { json.key("sp"); json.numbers(spring, places: 2) }
      if animation.repeatCount != 0 {
        json.key("rc")
        if animation.repeatsForever { json.int(-1) } else { json.number(animation.repeatCount, places: 2) }
      }
      if animation.autoreverses { json.key("ar"); json.int(1) }
      if let anchor = animation.anchor { json.key("o"); json.numbers(anchor) }
      json.close()
    }
    json.closeArray()
  }

  /// `sc`: `[containerId, first, last, x, y]` per scroll view.
  private static func write(scrolls: [(range: ReplayRange, scroll: ReplayScroll)], to json: inout JSONWriter) {
    json.key("sc")
    json.openArray()
    for (range, scroll) in scrolls {
      json.element()
      json.openArray()
      json.element(); json.int(scroll.containerId)
      json.element(); json.int(range.first)
      json.element(); json.int(range.last)
      json.element(); json.number(scroll.x)
      json.element(); json.number(scroll.y)
      json.closeArray()
    }
    json.closeArray()
  }

  static func resource(_ resource: ReplayResource) -> String {
    var json = JSONWriter()
    json.open()
    json.key("v"); json.int(version)
    json.key("id"); json.string(resource.id)
    json.key("mt"); json.string(resource.mimeType)
    json.key("w"); json.int(Int64(resource.width))
    json.key("h"); json.int(Int64(resource.height))
    json.key("d"); json.string(resource.data.base64EncodedString())
    json.close()
    return json.output
  }

  static func milliseconds(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded())
  }

  private static func write(_ wireframe: Wireframe, to json: inout JSONWriter) {
    json.open()
    json.key("id"); json.int(wireframe.id)
    json.key("k"); json.string(wireframe.kind.rawValue)
    json.key("f"); json.rect(wireframe.frame)
    if let clip = wireframe.clip { json.key("cl"); json.rect(clip) }
    if let background = wireframe.background { json.key("bg"); json.string(background.hex) }
    if let borderColor = wireframe.borderColor, wireframe.borderWidth > 0 {
      json.key("bc"); json.string(borderColor.hex)
      json.key("bw"); json.number(wireframe.borderWidth)
    }
    if wireframe.cornerRadius > 0 { json.key("cr"); json.number(wireframe.cornerRadius) }
    if wireframe.opacity < 1 { json.key("op"); json.number(wireframe.opacity, places: 2) }
    if let text = wireframe.text { json.key("t"); write(text, to: &json) }
    if let imageId = wireframe.imageId { json.key("im"); json.string(imageId) }
    if let label = wireframe.label { json.key("lb"); json.string(label) }
    if let gradient = wireframe.gradient { json.key("gr"); write(gradient, to: &json) }
    if let path = wireframe.path { json.key("pa"); write(path, to: &json) }
    if let asset = wireframe.asset { json.key("ai"); write(asset, to: &json) }
    if let map = wireframe.map { json.key("mp"); write(map, to: &json) }
    if let clipPath = wireframe.clipPath { json.key("cp"); write(clipPath, to: &json) }
    if let video = wireframe.video { json.key("vd"); write(video, to: &json) }
    json.close()
  }

  private static func write(_ update: WireframeMutation.Update, to json: inout JSONWriter) {
    json.open()
    json.key("id"); json.int(update.id)
    if let kind = update.kind { json.key("k"); json.string(kind.rawValue) }
    if let frame = update.frame { json.key("f"); json.rect(frame) }
    if let clip = update.clip {
      json.key("cl"); if let clip { json.rect(clip) } else { json.null() }
    }
    if let background = update.background {
      json.key("bg"); if let background { json.string(background.hex) } else { json.null() }
    }
    if let borderColor = update.borderColor {
      json.key("bc"); if let borderColor { json.string(borderColor.hex) } else { json.null() }
    }
    if let borderWidth = update.borderWidth { json.key("bw"); json.number(borderWidth) }
    if let cornerRadius = update.cornerRadius { json.key("cr"); json.number(cornerRadius) }
    if let opacity = update.opacity { json.key("op"); json.number(opacity, places: 2) }
    if let text = update.text {
      json.key("t"); if let text { write(text, to: &json) } else { json.null() }
    }
    if let imageId = update.imageId {
      json.key("im"); if let imageId { json.string(imageId) } else { json.null() }
    }
    if let label = update.label {
      json.key("lb"); if let label { json.string(label) } else { json.null() }
    }
    if let gradient = update.gradient {
      json.key("gr"); if let gradient { write(gradient, to: &json) } else { json.null() }
    }
    if let path = update.path {
      json.key("pa"); if let path { write(path, to: &json) } else { json.null() }
    }
    if let asset = update.asset {
      json.key("ai"); if let asset { write(asset, to: &json) } else { json.null() }
    }
    if let map = update.map {
      json.key("mp"); if let map { write(map, to: &json) } else { json.null() }
    }
    if let clipPath = update.clipPath {
      json.key("cp"); if let clipPath { write(clipPath, to: &json) } else { json.null() }
    }
    if let video = update.video {
      json.key("vd"); if let video { write(video, to: &json) } else { json.null() }
    }
    json.close()
  }

  private static func write(_ gradient: ReplayGradient, to json: inout JSONWriter) {
    json.open()
    json.key("ty"); json.string(gradient.kind.rawValue)
    json.key("c")
    json.openArray()
    for color in gradient.colors { json.element(); json.string(color.hex) }
    json.closeArray()
    json.key("l"); json.numbers(gradient.locations, places: 3)
    json.key("p"); json.numbers([gradient.startX, gradient.startY, gradient.endX, gradient.endY], places: 3)
    json.close()
  }

  private static func write(_ asset: ReplayAsset, to json: inout JSONWriter) {
    json.open()
    if let sha256 = asset.sha256 { json.key("h"); json.string(sha256) }
    if let url = asset.url { json.key("u"); json.string(url) }
    if let mimeType = asset.mimeType { json.key("mt"); json.string(mimeType) }
    if let loopStartMs = asset.loopStartMs { json.key("st"); json.int(loopStartMs) }
    json.close()
  }

  private static func write(_ map: ReplayMap, to json: inout JSONWriter) {
    json.open()
    if let camera = map.camera {
      json.key("c"); json.numbers([camera.latitude, camera.longitude], places: 6)
      json.key("span"); json.numbers([camera.latitudeSpan, camera.longitudeSpan], places: 6)
      if camera.heading != 0 { json.key("hd"); json.number(camera.heading) }
      if camera.pitch != 0 { json.key("pt"); json.number(camera.pitch) }
    }
    json.key("ty"); json.string(map.mapType.rawValue)
    if map.isDark { json.key("dk"); json.int(1) }
    json.close()
  }

  private static func write(_ clipPath: ReplayClipPath, to json: inout JSONWriter) {
    json.open()
    json.key("o"); json.numbers([clipPath.originX, clipPath.originY])
    json.key("d"); json.string(clipPath.d)
    if clipPath.evenOdd { json.key("eo"); json.int(1) }
    json.close()
  }

  private static func write(_ video: ReplayVideo, to json: inout JSONWriter) {
    json.open()
    json.key("st"); json.string(video.state.rawValue)
    if let time = video.time { json.key("t"); json.int(time) }
    if let anchor = video.anchor { json.key("at"); json.int(anchor) }
    if let duration = video.duration { json.key("d"); json.int(duration) }
    json.key("r"); json.number(video.rate, places: 2)
    if let videoRect = video.videoRect { json.key("vr"); json.rect(videoRect) }
    if let url = video.url { json.key("u"); json.string(url) }
    json.close()
  }

  private static func write(_ path: ReplayPath, to json: inout JSONWriter) {
    json.open()
    if let d = path.d { json.key("d"); json.string(d) }
    if let fill = path.fill { json.key("fc"); json.string(fill.hex) }
    if let stroke = path.stroke {
      json.key("sc"); json.string(stroke.hex)
      json.key("lw"); json.number(path.lineWidth)
    }
    if !path.dash.isEmpty { json.key("dp"); json.numbers(path.dash) }
    if path.evenOdd { json.key("eo"); json.int(1) }
    json.close()
  }

  private static func write(_ text: ReplayText, to json: inout JSONWriter) {
    json.open()
    if let value = text.value { json.key("v"); json.string(value) }
    if text.maskedLength > 0 { json.key("m"); json.int(Int64(text.maskedLength)) }
    if let color = text.color { json.key("c"); json.string(color.hex) }
    json.key("s"); json.number(text.fontSize)
    if text.isBold { json.key("b"); json.int(1) }
    if let weight = text.weight { json.key("wt"); json.int(Int64(weight)) }
    if text.alignment != .left { json.key("a"); json.string(text.alignment.rawValue) }
    if text.isTopAligned { json.key("top"); json.int(1) }
    if text.maximumLines != 1 { json.key("ln"); json.int(text.maximumLines) }
    if let family = text.family { json.key("ff"); json.string(family.rawValue) }
    if let scale = text.minimumScaleFactor { json.key("ms"); json.number(scale, places: 2) }
    if let truncation = text.truncation { json.key("tr"); json.string(truncation.rawValue) }
    if !text.colorRuns.isEmpty {
      json.key("sp")
      json.openArray()
      for run in text.colorRuns {
        json.element()
        json.openArray()
        json.element(); json.int(run.start)
        json.element(); json.int(run.length)
        json.element(); json.string(run.color.hex)
        json.closeArray()
      }
      json.closeArray()
    }
    if text.fitsFrameWidth { json.key("fit"); json.int(1) }
    json.close()
  }
}

/// A minimal JSON writer: no reflection, no intermediate dictionaries, keys in call order.
struct JSONWriter {
  private(set) var output = ""
  private var needsComma: [Bool] = []

  init() { output.reserveCapacity(4096) }

  mutating func open() { output.append("{"); needsComma.append(false) }
  mutating func close() { output.append("}"); needsComma.removeLast() }
  mutating func openArray() { output.append("["); needsComma.append(false) }
  mutating func closeArray() { output.append("]"); needsComma.removeLast() }

  mutating func key(_ name: String) {
    separate()
    output.append("\"")
    output.append(name)
    output.append("\":")
  }

  /// Starts the next array element.
  mutating func element() { separate() }

  mutating func int(_ value: Int64) { output.append(String(value)) }
  mutating func int(_ value: Int) { output.append(String(value)) }
  mutating func null() { output.append("null") }

  mutating func number(_ value: Double, places: Int = 1) {
    guard value.isFinite else { output.append("0"); return }
    if value == value.rounded(), abs(value) < 1e15 {
      output.append(String(Int64(value)))
      return
    }
    let factor = pow(10, Double(places))
    let rounded = (value * factor).rounded() / factor
    guard rounded.isFinite else { output.append("0"); return }
    guard abs(rounded) < 1e15 else { output.append(String(format: "%.0f", rounded)); return }
    if rounded == rounded.rounded() {
      output.append(String(Int64(rounded)))
    } else {
      output.append(String(format: "%.\(places)f", rounded))
      while output.hasSuffix("0") { output.removeLast() }
    }
  }

  mutating func numbers(_ values: [Double], places: Int = 1) {
    openArray()
    for value in values { element(); number(value, places: places) }
    closeArray()
  }

  mutating func rect(_ rect: ReplayRect) {
    numbers([rect.x, rect.y, rect.width, rect.height])
  }

  mutating func string(_ value: String) {
    output.append("\"")
    for scalar in value.unicodeScalars {
      switch scalar {
      case "\"": output.append("\\\"")
      case "\\": output.append("\\\\")
      case "\n": output.append("\\n")
      case "\r": output.append("\\r")
      case "\t": output.append("\\t")
      case _ where scalar.value < 0x20:
        output.append(String(format: "\\u%04x", scalar.value))
      default:
        output.unicodeScalars.append(scalar)
      }
    }
    output.append("\"")
  }

  private mutating func separate() {
    guard !needsComma.isEmpty else { return }
    if needsComma[needsComma.count - 1] { output.append(",") } else { needsComma[needsComma.count - 1] = true }
  }
}
