/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Combine
import OpenTelemetryApi
import SwiftUI
import UIKit

private enum TimelineStyle {
  static let clock: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss.SSS"
    return formatter
  }()

  static func duration(_ interval: TimeInterval) -> String {
    interval < 1 ? String(format: "%.0f ms", interval * 1000) : String(format: "%.2f s", interval)
  }

  static func status(_ status: Status) -> String {
    if case let .error(description) = status { return "error: \(description)" }
    return status.name
  }

  static func icon(for entry: TimelineEntry) -> String {
    switch entry.kind {
    case .span: "chart.bar.doc.horizontal"
    case .log: "text.alignleft"
    case .event: "bolt.fill"
    }
  }

  static func color(for entry: TimelineEntry) -> Color {
    if entry.isError { return .red }
    switch entry.kind {
    case .span: return entry.isInFlight ? .orange : .green
    case .log: return .gray
    case .event: return .purple
    }
  }

  static func badge(for entry: TimelineEntry) -> String {
    switch entry.kind {
    case .span:
      if entry.isInFlight { return "in flight" }
      if case .error = entry.status { return "error" }
      return entry.duration.map(duration) ?? "ended"
    case .log:
      return entry.severity?.description.lowercased() ?? "log"
    case .event:
      return "event"
    }
  }
}

/// A tab of what this launch produced, newest first: the Telemetry tab lists spans and plain logs,
/// the Events tab lists events, the log records that carry an event name.
struct TelemetryTimelineView: View {
  enum Mode {
    case timeline
    case events

    var title: String {
      switch self {
      case .timeline: "Telemetry"
      case .events: "Events"
      }
    }
  }

  enum Filter: String, CaseIterable, Identifiable {
    case all = "All"
    case spans = "Spans"
    case logs = "Logs"

    var id: String { rawValue }

    func includes(_ entry: TimelineEntry) -> Bool {
      switch self {
      case .all: entry.kind != .event
      case .spans: entry.kind == .span
      case .logs: entry.kind == .log
      }
    }
  }

  let mode: Mode
  @ObservedObject var timeline = TelemetryTimeline.shared
  @State private var filter = Filter.all
  @State private var path: [String] = []

  var body: some View {
    NavigationStack(path: $path) {
      List {
        Section {
          if mode == .timeline {
            Picker("Show", selection: $filter) {
              ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
          }
          Toggle(isOn: $timeline.isBarEnabled) {
            Text("Floating telemetry bar")
              .font(.system(.caption, design: .monospaced, weight: .medium))
          }
        } footer: {
          Text(summary)
            .font(.system(.caption2, design: .monospaced))
        }

        Section {
          let visible = timeline.entries.filter(includes)
          if visible.isEmpty {
            Text(emptyText)
              .font(.system(.caption, design: .monospaced))
              .foregroundColor(.secondary)
          }
          ForEach(visible) { entry in
            NavigationLink(value: entry.id) {
              TimelineRow(entry: entry)
            }
          }
        }
      }
      .navigationTitle(mode.title)
      .navigationDestination(for: String.self) { id in
        TimelineEntryDetailView(entryId: id, path: $path)
      }
      .toolbar {
        ToolbarItem(placement: .navigationBarTrailing) {
          Button(role: .destructive) {
            timeline.clear()
          } label: {
            Label("Clear", systemImage: "trash")
          }
        }
      }
    }
  }

  private func includes(_ entry: TimelineEntry) -> Bool {
    switch mode {
    case .timeline: filter.includes(entry)
    case .events: entry.kind == .event
    }
  }

  private var emptyText: String {
    switch mode {
    case .timeline: "Nothing yet. Load stories or use Settings → Custom Span / Log."
    case .events: "No events yet. A new session emits session.start."
    }
  }

  private var summary: String {
    let entries = timeline.entries
    var text: String
    switch mode {
    case .timeline:
      text = "\(entries.filter { $0.kind == .span }.count) spans · \(entries.filter { $0.kind == .log }.count) logs · \(timeline.inFlightCount) in flight"
    case .events:
      let events = entries.filter { $0.kind == .event }
      text = "\(events.count) events · \(Set(events.map(\.name)).count) names"
    }
    if timeline.droppedCount > 0 {
      text += " · \(timeline.droppedCount) oldest dropped"
    }
    return text + ". Shows what the SDK handed to its exporters, not what reached a collector."
  }
}

private struct TimelineRow: View {
  let entry: TimelineEntry

  var body: some View {
    HStack(alignment: .top, spacing: 8) {
      Image(systemName: TimelineStyle.icon(for: entry))
        .foregroundColor(TimelineStyle.color(for: entry))
        .frame(width: 18)
      VStack(alignment: .leading, spacing: 2) {
        Text(entry.name)
          .font(.system(.caption, design: .monospaced, weight: .semibold))
          .lineLimit(2)
        Text("\(TimelineStyle.clock.string(from: entry.timestamp)) · \(entry.scope)")
          .font(.system(.caption2, design: .monospaced))
          .foregroundColor(.secondary)
          .lineLimit(1)
        if let summary = entry.summary {
          Text(summary)
            .font(.system(.caption2, design: .monospaced))
            .foregroundColor(.secondary)
            .lineLimit(1)
        }
        if entry.kind == .event {
          ForEach(entry.attributes.filter { !$0.key.hasPrefix("session.") }.prefix(3), id: \.self) { attribute in
            Text("\(attribute.key) = \(attribute.value)")
              .font(.system(.caption2, design: .monospaced))
              .foregroundColor(.secondary)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }
      }
      Spacer(minLength: 4)
      Text(TimelineStyle.badge(for: entry))
        .font(.system(.caption2, design: .monospaced, weight: .medium))
        .foregroundColor(.white)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(TimelineStyle.color(for: entry), in: Capsule())
    }
    .padding(.vertical, 2)
  }
}

private struct TimelineEntryDetailView: View {
  let entryId: String
  @Binding var path: [String]
  @ObservedObject var timeline = TelemetryTimeline.shared

  var body: some View {
    if let entry = timeline.entries.first(where: { $0.id == entryId }) {
      List {
        Section("Summary") {
          field("name", entry.name)
          field("scope", entry.scope)
          field(entry.kind == .span ? "start" : "time", TimelineStyle.clock.string(from: entry.timestamp))
          if entry.kind == .span {
            field("duration", entry.duration.map(TimelineStyle.duration) ?? "in flight")
            field("kind", entry.spanKind?.rawValue ?? "-")
            field("status", entry.status.map(TimelineStyle.status) ?? "-")
          } else {
            field("severity", entry.severity?.description ?? "-")
            if let body = entry.body { field("body", body) }
          }
        }

        Section("Attributes (\(entry.attributes.count))") {
          if entry.attributes.isEmpty {
            Text("none").font(.system(.caption, design: .monospaced)).foregroundColor(.secondary)
          }
          ForEach(entry.attributes, id: \.self) { field($0.key, $0.value) }
        }

        if !entry.events.isEmpty {
          Section("Span events (\(entry.events.count))") {
            ForEach(entry.events, id: \.self) { event in
              VStack(alignment: .leading, spacing: 2) {
                Text("\(TimelineStyle.clock.string(from: event.timestamp)) \(event.name)")
                  .font(.system(.caption, design: .monospaced, weight: .semibold))
                ForEach(event.attributes, id: \.self) { attribute in
                  Text("\(attribute.key) = \(attribute.value)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundColor(.secondary)
                }
              }
            }
          }
        }

        if let traceId = entry.traceId {
          Section("Trace") {
            TraceWaterfall(entries: timeline.entries(inTrace: traceId), selectedId: entry.id) { id in
              if id != entry.id { path.append(id) }
            }
          }
        }

        Section("Context") {
          field("trace id", entry.traceId ?? "-")
          if let spanId = entry.spanId { field("span id", spanId) }
          field(entry.kind == .span ? "parent" : "span", entry.parentSpanId ?? "-")
        }
      }
      .navigationTitle(entry.kind == .span ? "Span" : entry.kind == .event ? "Event" : "Log record")
      .navigationBarTitleDisplayMode(.inline)
    } else {
      Text("This entry was cleared or dropped from the timeline.")
        .font(.system(.caption, design: .monospaced))
        .foregroundColor(.secondary)
    }
  }

  private func field(_ key: String, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      Text(key)
        .foregroundColor(.secondary)
      Spacer(minLength: 0)
      Text(value)
        .multilineTextAlignment(.trailing)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
    .font(.system(.caption, design: .monospaced))
  }
}

/// The spans and logs of one trace on a shared time axis, indented by parent.
private struct TraceWaterfall: View {
  let entries: [TimelineEntry]
  let selectedId: String
  let onSelect: (String) -> Void

  var body: some View {
    let start = entries.map(\.timestamp).min() ?? Date()
    let end = entries.map { $0.endTime ?? ($0.isInFlight ? Date() : $0.timestamp) }.max() ?? start
    let total = max(end.timeIntervalSince(start), 0.001)
    let depths = depthsBySpanId()

    VStack(alignment: .leading, spacing: 6) {
      Text("\(entries.count) items over \(TimelineStyle.duration(total))")
        .font(.system(.caption2, design: .monospaced))
        .foregroundColor(.secondary)
      ForEach(entries) { entry in
        let depth = entry.kind == .span
          ? depths[entry.spanId ?? ""] ?? 0
          : (depths[entry.parentSpanId ?? ""] ?? -1) + 1
        VStack(alignment: .leading, spacing: 1) {
          Text(entry.name)
            .font(.system(.caption2, design: .monospaced, weight: entry.id == selectedId ? .bold : .regular))
            .lineLimit(1)
            .padding(.leading, CGFloat(depth) * 8)
          GeometryReader { proxy in
            let offset = CGFloat(entry.timestamp.timeIntervalSince(start) / total) * proxy.size.width
            if entry.kind == .span {
              let length = (entry.endTime ?? Date()).timeIntervalSince(entry.timestamp)
              RoundedRectangle(cornerRadius: 2)
                .fill(TimelineStyle.color(for: entry).opacity(entry.id == selectedId ? 1 : 0.6))
                .frame(width: max(3, CGFloat(length / total) * proxy.size.width), height: 8)
                .offset(x: min(offset, proxy.size.width - 3))
            } else {
              Circle()
                .fill(TimelineStyle.color(for: entry))
                .frame(width: 8, height: 8)
                .offset(x: min(offset, proxy.size.width - 8))
            }
          }
          .frame(height: 8)
        }
        .contentShape(Rectangle())
        .onTapGesture { onSelect(entry.id) }
      }
    }
    .padding(.vertical, 4)
  }

  private func depthsBySpanId() -> [String: Int] {
    var parents: [String: String] = [:]
    for entry in entries where entry.kind == .span {
      if let spanId = entry.spanId { parents[spanId] = entry.parentSpanId }
    }
    var depths: [String: Int] = [:]
    for spanId in parents.keys {
      var depth = 0
      var current = parents[spanId]
      while let parent = current, parents.keys.contains(parent), depth < parents.count {
        depth += 1
        current = parents[parent]
      }
      depths[spanId] = depth
    }
    return depths
  }
}

/// A floating bar naming the latest span or log record. Tap it to see the recent ones.
struct TelemetryBar: View {
  @ObservedObject var timeline = TelemetryTimeline.shared
  @State private var isExpanded = false

  private static let recentCount = 6

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        if let latest = timeline.latest {
          Image(systemName: TimelineStyle.icon(for: latest.entry))
            .foregroundColor(TimelineStyle.color(for: latest.entry))
          Text(latest.entry.summary.map { "\(latest.entry.name) \($0)" } ?? latest.entry.name)
            .fontWeight(.semibold)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 4)
          Text(changeLabel(latest))
            .foregroundColor(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(TimelineStyle.color(for: latest.entry), in: Capsule())
        } else {
          Image(systemName: "waveform.path.ecg")
          Text("No telemetry yet")
            .fontWeight(.semibold)
          Spacer(minLength: 4)
        }
        Text("\(timeline.entries.count)")
          .foregroundColor(.secondary)
        Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
          .foregroundColor(.secondary)
      }
      if isExpanded {
        Divider()
        ForEach(timeline.entries.prefix(Self.recentCount)) { entry in
          HStack(spacing: 6) {
            Image(systemName: TimelineStyle.icon(for: entry))
              .foregroundColor(TimelineStyle.color(for: entry))
              .frame(width: 16)
            Text(entry.summary.map { "\(entry.name) \($0)" } ?? entry.name)
              .lineLimit(1)
              .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(TimelineStyle.badge(for: entry))
              .foregroundColor(.secondary)
          }
        }
        Button {
          if let latest = timeline.latest { timeline.showEntries?(latest.entry.kind) }
          withAnimation(.easeInOut(duration: 0.2)) { isExpanded = false }
        } label: {
          Label("Open timeline", systemImage: "list.bullet.rectangle")
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
      }
    }
    .font(.system(.caption, design: .monospaced))
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    .shadow(radius: 4)
    .padding(.horizontal, 12)
    .contentShape(Rectangle())
    .onTapGesture {
      withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
    }
    .animation(.easeInOut(duration: 0.2), value: timeline.latest)
  }

  private func changeLabel(_ latest: TelemetryTimeline.Latest) -> String {
    switch latest.change {
    case .started: "started"
    case .ended: TimelineStyle.badge(for: latest.entry)
    case .emitted: TimelineStyle.badge(for: latest.entry)
    }
  }
}

/// A window above the app that shows `TelemetryBar` and passes every other touch through.
///
/// A separate window keeps the bar above sheets and out of the app's own view hierarchy. It
/// sits above the tab bar, so it does not cover a bar pinned to the top of the screen.
final class TelemetryBarWindow: UIWindow {
  private var cancellable: AnyCancellable?
  /// The bar's frame in window coordinates. Touches outside it reach the app beneath.
  private var barFrame: CGRect = .zero

  override init(windowScene: UIWindowScene) {
    super.init(windowScene: windowScene)
    windowLevel = .alert + 1
    backgroundColor = .clear

    let host = UIHostingController(rootView: TelemetryBarContainer { [weak self] frame in
      self?.barFrame = frame
    })
    host.view.backgroundColor = .clear
    rootViewController = host

    cancellable = TelemetryTimeline.shared.$isBarEnabled
      .receive(on: DispatchQueue.main)
      .sink { [weak self] isEnabled in self?.isHidden = !isEnabled }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // SwiftUI handles touches in the hosting view itself, so the view a hit test returns cannot
  // tell the bar from the empty space around it; the bar's frame can.
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    barFrame.contains(point) ? super.hitTest(point, with: event) : nil
  }
}

private struct TelemetryBarContainer: View {
  let onBarFrameChange: (CGRect) -> Void

  var body: some View {
    VStack {
      Spacer()
      TelemetryBar()
        .background(GeometryReader { proxy in
          Color.clear
            .onAppear { onBarFrameChange(proxy.frame(in: .global)) }
            .onChange(of: proxy.frame(in: .global)) { onBarFrameChange($0) }
        })
    }
    .padding(.bottom, 56)
    .ignoresSafeArea(.keyboard)
  }
}
