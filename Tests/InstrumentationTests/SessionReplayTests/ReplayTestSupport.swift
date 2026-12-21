/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
@testable import OpenTelemetrySdk
@testable import SessionReplay

func shape(_ id: Int64, _ x: Double, _ y: Double, _ width: Double, _ height: Double,
           color: ReplayColor? = ReplayColor(red: 255, green: 255, blue: 255)) -> Wireframe {
  Wireframe(id: id, kind: .shape, frame: ReplayRect(x: x, y: y, width: width, height: height), background: color)
}

func label(_ id: Int64, _ value: String, _ x: Double = 10, _ y: Double = 10) -> Wireframe {
  Wireframe(id: id, kind: .text, frame: ReplayRect(x: x, y: y, width: 200, height: 20),
            text: ReplayText(value: value, color: ReplayColor(red: 0, green: 0, blue: 0), fontSize: 17))
}

let phone = ReplayViewport(width: 390, height: 844, scale: 3)

func frame(_ wireframes: [Wireframe], at seconds: TimeInterval = 0, screen: String? = "Home") -> ReplayFrame {
  ReplayFrame(timestamp: Date(timeIntervalSince1970: 1_700_000_000 + seconds), viewport: phone, screen: screen,
              wireframes: wireframes)
}

/// A logger whose records land in memory.
final class RecordedLogs {
  let exporter = InMemoryLogRecordExporter()
  let provider: LoggerProviderSdk

  init() {
    provider = LoggerProviderBuilder().with(processors: [SimpleLogRecordProcessor(logRecordExporter: exporter)]).build()
  }

  var logger: Logger { provider.loggerBuilder(instrumentationScopeName: ReplayConstants.instrumentationScope).build() }
  var records: [ReadableLogRecord] { exporter.getFinishedLogRecords() }
  var eventNames: [String?] { records.map(\.eventName) }

  func body(_ index: Int) throws -> [String: Any] {
    guard case let .string(text)? = records[index].body else { throw ReplayTestError.noBody }
    return try XCTUnwrapDictionary(JSONSerialization.jsonObject(with: Data(text.utf8)))
  }
}

enum ReplayTestError: Error { case noBody, notADictionary }

func XCTUnwrapDictionary(_ value: Any) throws -> [String: Any] {
  guard let dictionary = value as? [String: Any] else { throw ReplayTestError.notADictionary }
  return dictionary
}

/// Decodes the wire format the way a player does, so tests can check that what was sent rebuilds
/// what was captured.
enum WireDecoder {
  static func wireframes(fromSnapshot body: [String: Any]) -> [Wireframe] {
    (body["wf"] as? [[String: Any]] ?? []).map(wireframe)
  }

  static func apply(mutation body: [String: Any], to wireframes: [Wireframe]) -> [Wireframe] {
    var result = wireframes
    let removed = Set((body["rm"] as? [NSNumber] ?? []).map(\.int64Value))
    result.removeAll { removed.contains($0.id) }
    for entry in body["add"] as? [[Any]] ?? [] {
      let previous = (entry[0] as? NSNumber)?.int64Value
      let added = wireframe(entry[1] as! [String: Any])
      if let previous, let index = result.firstIndex(where: { $0.id == previous }) {
        result.insert(added, at: index + 1)
      } else {
        result.insert(added, at: 0)
      }
    }
    for update in body["up"] as? [[String: Any]] ?? [] {
      let id = (update["id"] as! NSNumber).int64Value
      guard let index = result.firstIndex(where: { $0.id == id }) else { continue }
      var merged = encode(result[index])
      for (key, value) in update { merged[key] = value is NSNull ? nil : value }
      result[index] = wireframe(merged)
    }
    return result
  }

  static func encode(_ wireframe: Wireframe) -> [String: Any] {
    let snapshot = ReplayEncoder.snapshot(ReplayFrame(timestamp: Date(), viewport: phone, screen: nil, wireframes: [wireframe]),
                                          stats: ReplayCaptureStats())
    let body = try! JSONSerialization.jsonObject(with: Data(snapshot.utf8)) as! [String: Any]
    return (body["wf"] as! [[String: Any]])[0]
  }

  static func wireframe(_ json: [String: Any]) -> Wireframe {
    func rect(_ value: Any?) -> ReplayRect? {
      guard let values = value as? [NSNumber], values.count == 4 else { return nil }
      return ReplayRect(x: values[0].doubleValue, y: values[1].doubleValue, width: values[2].doubleValue, height: values[3].doubleValue)
    }
    func color(_ value: Any?) -> ReplayColor? {
      guard let hex = value as? String, let number = UInt32(hex, radix: 16) else { return nil }
      if hex.count == 6 {
        return ReplayColor(red: UInt8(number >> 16 & 0xFF), green: UInt8(number >> 8 & 0xFF), blue: UInt8(number & 0xFF))
      }
      return ReplayColor(red: UInt8(number >> 24 & 0xFF), green: UInt8(number >> 16 & 0xFF), blue: UInt8(number >> 8 & 0xFF),
                         alpha: UInt8(number & 0xFF))
    }
    var text: ReplayText?
    if let t = json["t"] as? [String: Any] {
      text = ReplayText(value: t["v"] as? String, maskedLength: (t["m"] as? NSNumber)?.intValue ?? 0, color: color(t["c"]),
                        fontSize: (t["s"] as? NSNumber)?.doubleValue ?? 0, isBold: t["b"] != nil, weight: (t["wt"] as? NSNumber)?.intValue,
                        alignment: ReplayText.Alignment(rawValue: t["a"] as? String ?? "l") ?? .left, isTopAligned: t["top"] != nil,
                        maximumLines: (t["ln"] as? NSNumber)?.intValue ?? 1,
                        family: (t["ff"] as? String).flatMap(ReplayText.Family.init(rawValue:)))
    }
    return Wireframe(id: (json["id"] as! NSNumber).int64Value, kind: Wireframe.Kind(rawValue: json["k"] as! String)!,
                     frame: rect(json["f"])!, clip: rect(json["cl"]), background: color(json["bg"]),
                     borderColor: color(json["bc"]), borderWidth: (json["bw"] as? NSNumber)?.doubleValue ?? 0,
                     cornerRadius: (json["cr"] as? NSNumber)?.doubleValue ?? 0, opacity: (json["op"] as? NSNumber)?.doubleValue ?? 1,
                     text: text, imageId: json["im"] as? String, label: json["lb"] as? String)
  }
}

/// A deterministic generator, so randomized tests fail the same way every run.
struct SeededGenerator: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
