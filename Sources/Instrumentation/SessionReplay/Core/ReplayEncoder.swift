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

  public init(walks: Int = 0, mainThreadMicros: Int = 0) {
    self.walks = walks
    self.mainThreadMicros = mainThreadMicros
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
    json.key("st"); json.numbers([Double(stats.walks), Double(stats.mainThreadMicros)])
    json.close()
    return json.output
  }

  static func mutation(_ mutation: WireframeMutation, timestamp: Date, screen: String??,
                       viewport: ReplayViewport?, touches: [ReplayTouch], stats: ReplayCaptureStats) -> String {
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
    json.key("st"); json.numbers([Double(stats.walks), Double(stats.mainThreadMicros)])
    json.close()
    return json.output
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
    json.close()
  }

  private static func write(_ text: ReplayText, to json: inout JSONWriter) {
    json.open()
    if let value = text.value { json.key("v"); json.string(value) }
    if text.maskedLength > 0 { json.key("m"); json.int(Int64(text.maskedLength)) }
    if let color = text.color { json.key("c"); json.string(color.hex) }
    json.key("s"); json.number(text.fontSize)
    if text.isBold { json.key("b"); json.int(1) }
    if text.alignment != .left { json.key("a"); json.string(text.alignment.rawValue) }
    if text.isTopAligned { json.key("top"); json.int(1) }
    if text.maximumLines != 1 { json.key("ln"); json.int(text.maximumLines) }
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
    if rounded == rounded.rounded() {
      output.append(String(Int64(rounded)))
    } else {
      output.append(String(format: "%.\(places)f", rounded))
      while output.hasSuffix("0") { output.removeLast() }
    }
  }

  mutating func numbers(_ values: [Double]) {
    openArray()
    for value in values { element(); number(value) }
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
