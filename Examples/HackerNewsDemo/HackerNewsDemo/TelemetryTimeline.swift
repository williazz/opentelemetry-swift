/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
import OpenTelemetryProtocolExporterCommon
import OpenTelemetrySdk
import SwiftProtobuf

/// One span or log record as the SDK handed it to the processors, kept for the in-app timeline.
struct TimelineEntry: Identifiable, Equatable {
  enum Kind: Equatable {
    case span
    case log
    case event
  }

  struct Attribute: Hashable {
    let key: String
    let value: String
  }

  struct SpanEvent: Hashable {
    let timestamp: Date
    let name: String
    let attributes: [Attribute]
  }

  let id: String
  let kind: Kind
  let name: String
  let scope: String
  let timestamp: Date
  let endTime: Date?
  let traceId: String?
  let spanId: String?
  let parentSpanId: String?
  let spanKind: SpanKind?
  let status: Status?
  let severity: Severity?
  let body: String?
  /// A short line picked from well-known attributes, such as an HTTP span's status and URL.
  let summary: String?
  let attributes: [Attribute]
  let events: [SpanEvent]
  /// The record as OTLP/JSON, the shape a collector receives, with its resource and scope.
  let rawJSON: String

  var isInFlight: Bool { kind == .span && endTime == nil }

  var duration: TimeInterval? { endTime.map { $0.timeIntervalSince(timestamp) } }

  var isError: Bool {
    if status?.isError == true { return true }
    if let severity { return severity >= .error }
    return false
  }

  init(span: SpanData) {
    id = "span-\(span.spanId.hexString)"
    kind = .span
    name = span.name
    scope = span.instrumentationScope.name
    timestamp = span.startTime
    endTime = span.hasEnded ? span.endTime : nil
    traceId = span.traceId.hexString
    spanId = span.spanId.hexString
    parentSpanId = span.parentSpanId?.hexString
    spanKind = span.kind
    status = span.status
    severity = nil
    body = nil
    summary = Self.summary(span.attributes)
    attributes = Self.sorted(span.attributes)
    events = span.events.map {
      SpanEvent(timestamp: $0.timestamp, name: $0.name, attributes: Self.sorted($0.attributes))
    }
    rawJSON = Self.otlpJSON(SpanAdapter.toProtoResourceSpans(spanDataList: [span]).first)
  }

  init(log: ReadableLogRecord) {
    id = "log-\(UUID().uuidString)"
    kind = log.eventName == nil ? .log : .event
    name = log.eventName ?? log.body?.description ?? "log"
    scope = log.instrumentationScopeInfo.name
    timestamp = log.timestamp
    endTime = nil
    let spanContext = log.spanContext.flatMap { $0.isValid ? $0 : nil }
    traceId = spanContext?.traceId.hexString
    spanId = nil
    parentSpanId = spanContext?.spanId.hexString
    spanKind = nil
    status = nil
    severity = log.severity
    body = log.body?.description
    summary = log.eventName == nil ? nil : body ?? Self.summary(log.attributes) ?? log.attributes["session.id"]?.description
    attributes = Self.sorted(log.attributes)
    events = []
    rawJSON = Self.otlpJSON(LogRecordAdapter.toProtoResourceRecordLog(logRecordList: [log]).first)
  }

  private static func summary(_ attributes: [String: AttributeValue]) -> String? {
    let status = (attributes["http.response.status_code"] ?? attributes["http.status_code"])?.description
    if let url = (attributes["url.full"] ?? attributes["http.url"])?.description,
       let components = URLComponents(string: url) {
      return [status, (components.host ?? "") + components.path].compactMap { $0 }.joined(separator: " ")
    }
    return attributes["app.start.type"]?.description
  }

  private static func sorted(_ attributes: [String: AttributeValue]) -> [Attribute] {
    attributes.map { Attribute(key: $0.key, value: $0.value.description) }.sorted { $0.key < $1.key }
  }

  private static func otlpJSON(_ message: (some SwiftProtobuf.Message)?) -> String {
    guard let message else { return "{}" }
    do {
      let object = try JSONSerialization.jsonObject(with: message.jsonUTF8Data())
      let data = try JSONSerialization.data(
        withJSONObject: hexIds(object),
        options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
      )
      return String(decoding: data, as: UTF8.self)
    } catch {
      return "Could not encode as JSON: \(error)"
    }
  }

  /// OTLP/JSON writes trace and span ids as hex, where the protobuf JSON mapping writes base64.
  private static func hexIds(_ value: Any) -> Any {
    if let array = value as? [Any] { return array.map(hexIds) }
    guard let object = value as? [String: Any] else { return value }
    return object.reduce(into: [String: Any]()) { result, pair in
      if ["traceId", "spanId", "parentSpanId"].contains(pair.key),
         let base64 = pair.value as? String,
         let bytes = Data(base64Encoded: base64) {
        result[pair.key] = bytes.map { String(format: "%02x", $0) }.joined()
      } else {
        result[pair.key] = hexIds(pair.value)
      }
    }
  }
}

/// What the SDK produced in this launch, newest first, for the Telemetry tab and the floating bar.
///
/// Fed by `TimelineSpanProcessor` and `TimelineLogRecordProcessor` on the main queue. It holds a
/// bounded window so a long session cannot grow memory, and it never emits telemetry itself.
final class TelemetryTimeline: ObservableObject {
  static let shared = TelemetryTimeline()

  static let capacity = 500
  private static let barEnabledKey = "HackerNewsDemo.TelemetryBar.enabled"

  enum Change: Equatable {
    case started
    case ended
    case emitted
  }

  struct Latest: Equatable {
    let entry: TimelineEntry
    let change: Change
  }

  @Published private(set) var entries: [TimelineEntry] = []
  @Published private(set) var latest: Latest?
  @Published private(set) var droppedCount = 0
  @Published var isBarEnabled: Bool {
    didSet { UserDefaults.standard.set(isBarEnabled, forKey: Self.barEnabledKey) }
  }

  enum Filter: String, CaseIterable, Identifiable {
    case all = "All"
    case spans = "Spans"
    case logs = "Logs"
    case events = "Events"

    var id: String { rawValue }

    func includes(_ entry: TimelineEntry) -> Bool {
      switch self {
      case .all: true
      case .spans: entry.kind == .span
      case .logs: entry.kind == .log
      case .events: entry.kind == .event
      }
    }
  }

  /// The Telemetry tab's segment. Kept here so the floating bar can open the tab on events.
  @Published var filter = Filter.all

  /// Set by the scene so the floating bar can switch to the Telemetry tab.
  var showTimeline: (() -> Void)?

  private init() {
    isBarEnabled = UserDefaults.standard.bool(forKey: Self.barEnabledKey)
  }

  var inFlightCount: Int { entries.lazy.filter(\.isInFlight).count }

  func entries(inTrace traceId: String) -> [TimelineEntry] {
    entries.filter { $0.traceId == traceId }.sorted { $0.timestamp < $1.timestamp }
  }

  func record(_ entry: TimelineEntry, change: Change) {
    if let index = entries.firstIndex(where: { $0.id == entry.id }) {
      entries[index] = entry
    } else {
      entries.insert(entry, at: 0)
      if entries.count > Self.capacity {
        entries.removeLast()
        droppedCount += 1
      }
    }
    latest = Latest(entry: entry, change: change)
  }

  func clear() {
    entries.removeAll()
    latest = nil
    droppedCount = 0
  }
}

/// Copies every span into the timeline when it starts and again when it ends.
///
/// A processor rather than an exporter: it sees spans the moment they start, with no batching
/// delay, and sees what the exporters will be handed, after the processors registered before it,
/// such as `SessionSpanProcessor`, have stamped their attributes.
struct TimelineSpanProcessor: SpanProcessor {
  let isStartRequired = true
  let isEndRequired = true

  func onStart(parentContext: SpanContext?, span: ReadableSpan) {
    let entry = TimelineEntry(span: span.toSpanData())
    DispatchQueue.main.async {
      TelemetryTimeline.shared.record(entry, change: .started)
    }
  }

  mutating func onEnd(span: ReadableSpan) {
    let entry = TimelineEntry(span: span.toSpanData())
    DispatchQueue.main.async {
      TelemetryTimeline.shared.record(entry, change: .ended)
    }
  }

  mutating func shutdown(explicitTimeout: TimeInterval?) {}

  func forceFlush(timeout: TimeInterval?) {}
}

/// Copies every log record into the timeline, then passes it on unchanged.
///
/// Chained after `SessionLogRecordProcessor` and in front of the batch processor, so the
/// timeline shows the same session-stamped record the exporter receives.
final class TimelineLogRecordProcessor: LogRecordProcessor {
  private let nextProcessor: LogRecordProcessor

  init(nextProcessor: LogRecordProcessor) {
    self.nextProcessor = nextProcessor
  }

  func onEmit(logRecord: ReadableLogRecord) {
    let entry = TimelineEntry(log: logRecord)
    DispatchQueue.main.async {
      TelemetryTimeline.shared.record(entry, change: .emitted)
    }
    nextProcessor.onEmit(logRecord: logRecord)
  }

  func forceFlush(explicitTimeout: TimeInterval?) -> ExportResult {
    nextProcessor.forceFlush(explicitTimeout: explicitTimeout)
  }

  func shutdown(explicitTimeout: TimeInterval?) -> ExportResult {
    nextProcessor.shutdown(explicitTimeout: explicitTimeout)
  }
}
