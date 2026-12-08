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
/// continuously over a minute. A batch is admitted when the bucket holds its bytes, or when the
/// bucket is full, so one large full snapshot still gets through and empties it; otherwise it is
/// dropped and counted.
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
    guard refilled >= Double(bytes) || refilled >= capacity else {
      buckets[viewId] = (bytes: refilled, at: now)
      let count = dropped[viewId] ?? (batches: 0, bytes: 0)
      dropped[viewId] = (batches: count.batches + 1, bytes: count.bytes + bytes)
      return false
    }
    buckets[viewId] = (bytes: max(0, refilled - Double(bytes)), at: now)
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
