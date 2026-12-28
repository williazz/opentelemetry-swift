/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Events that the rrweb recorder in one web view's page posted together.
public struct ReplayWebBatch: Equatable, Sendable {
  /// The id of the web view's placeholder wireframe.
  public var viewId: Int64
  /// When the first event happened.
  public var timestamp: Date
  /// The events, as the JSON array the page wrote.
  public var events: String
  /// The web view's scroll view content insets in points: top, left, bottom, right.
  public var insets: [Double]

  public init(viewId: Int64, timestamp: Date, events: String, insets: [Double] = []) {
    self.viewId = viewId
    self.timestamp = timestamp
    self.events = events
    self.insets = insets
  }
}

/// Writes `session.replay.web` bodies, format `rrweb` version 1: `{v, ts, wv, in, ev}`, or, for a
/// batch over `maximumBodyBytes`, consecutive chunks `{v, ts, wv, in, ck: [index, count], ep}`
/// whose `ep` strings concatenate to the events array. `dr` reports batches and bytes dropped
/// since the previous body of the same web view.
enum ReplayWebEncoder {
  static let version = 1
  static let maximumBodyBytes = 128 * 1024

  static func bodies(_ batch: ReplayWebBatch, dropped: (batches: Int, bytes: Int)? = nil,
                     maximumBodyBytes: Int = maximumBodyBytes) -> [String] {
    let events = batch.events.utf8
    guard events.first == UInt8(ascii: "["), events.last == UInt8(ascii: "]") else { return [] }
    guard events.count > maximumBodyBytes else {
      var json = header(batch, dropped: dropped)
      json.key("ev")
      var body = json.output
      body.append(batch.events)
      body.append("}")
      return [body]
    }
    let parts = chunks(of: batch.events, maximumBytes: maximumBodyBytes)
    return parts.enumerated().map { index, part in
      var json = header(batch, dropped: index == 0 ? dropped : nil)
      json.key("ck"); json.numbers([Double(index), Double(parts.count)])
      json.key("ep"); json.string(part)
      json.close()
      return json.output
    }
  }

  private static func header(_ batch: ReplayWebBatch, dropped: (batches: Int, bytes: Int)?) -> JSONWriter {
    var json = JSONWriter()
    json.open()
    json.key("v"); json.int(version)
    json.key("ts"); json.int(ReplayEncoder.milliseconds(batch.timestamp))
    json.key("wv"); json.int(batch.viewId)
    if !batch.insets.isEmpty { json.key("in"); json.numbers(batch.insets) }
    if let dropped, dropped.batches > 0 { json.key("dr"); json.numbers([Double(dropped.batches), Double(dropped.bytes)]) }
    return json
  }

  /// Splits `text` into pieces of at most `maximumBytes` UTF-8 bytes, never inside a character's
  /// encoding.
  static func chunks(of text: String, maximumBytes: Int) -> [String] {
    let bytes = Array(text.utf8)
    var parts: [String] = []
    var start = 0
    while start < bytes.count {
      var end = min(start + maximumBytes, bytes.count)
      while end < bytes.count, end > start + 1, bytes[end] & 0xC0 == 0x80 { end -= 1 }
      parts.append(String(decoding: bytes[start ..< end], as: UTF8.self))
      start = end
    }
    return parts
  }
}

/// Caps the bytes each web view sends, as a bucket of `bytesPerMinute` bytes that refills
/// continuously over a minute. A batch is admitted while the bucket holds any bytes and may
/// overdraw it, so a full snapshot larger than what is left still gets through; batches are
/// dropped and counted until the refill repays the overdraft.
struct ReplayWebBudget {
  private let bytesPerMinute: Int
  private var buckets: [Int64: (bytes: Double, at: Date)] = [:]
  private var dropped: [Int64: (batches: Int, bytes: Int)] = [:]

  init(bytesPerMinute: Int) {
    self.bytesPerMinute = bytesPerMinute
  }

  /// Returns whether to send `bytes` for `viewId` at `now`.
  mutating func admit(viewId: Int64, bytes: Int, at now: Date) -> Bool {
    let capacity = Double(bytesPerMinute)
    let bucket = buckets[viewId] ?? (bytes: capacity, at: now)
    let refilled = min(capacity, bucket.bytes + max(0, now.timeIntervalSince(bucket.at)) * capacity / 60)
    guard refilled > 0 else {
      buckets[viewId] = (bytes: refilled, at: now)
      let count = dropped[viewId] ?? (batches: 0, bytes: 0)
      dropped[viewId] = (batches: count.batches + 1, bytes: count.bytes + bytes)
      return false
    }
    buckets[viewId] = (bytes: refilled - Double(bytes), at: now)
    return true
  }

  /// Returns and clears the batches and bytes dropped for `viewId` since the last call.
  mutating func takeDropped(viewId: Int64) -> (batches: Int, bytes: Int)? {
    dropped.removeValue(forKey: viewId)
  }

  mutating func reset() {
    buckets.removeAll()
    dropped.removeAll()
  }
}

/// The custom-scheme assets one web view's pages reported this session. A page hashes the images
/// it loads through schemes like `zim:` and posts them with a batch; each URL is sent once.
struct ReplayWebAssetLog {
  static let limit = 4096
  private var reported: Set<String> = []

  /// Returns `events`, a JSON array, with the `assets` not reported before appended as one
  /// `otel.asset` custom event at `timestampMs`: `{o, a: [[url relative to o, sha-256, media type]]}`.
  mutating func appending(_ assets: [[String]], origin: String, timestampMs: Int64, to events: String) -> String {
    let fresh = assets.filter { asset in
      guard asset.count == 3, !reported.contains(origin + asset[0]) else { return false }
      if reported.count < Self.limit { reported.insert(origin + asset[0]) }
      return true
    }
    let event: [String: Any] = ["type": 5, "timestamp": timestampMs,
                                "data": ["tag": "otel.asset", "payload": ["o": origin, "a": fresh]]]
    guard !fresh.isEmpty, events.hasPrefix("["), events.hasSuffix("]"),
          let data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys, .withoutEscapingSlashes])
    else { return events }
    let json = String(decoding: data, as: UTF8.self)
    return events.dropLast().trimmingCharacters(in: .whitespaces) == "[" ? "[\(json)]" : "\(events.dropLast()),\(json)]"
  }
}
