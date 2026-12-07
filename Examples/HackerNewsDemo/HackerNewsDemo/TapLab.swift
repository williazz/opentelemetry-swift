/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import InteractionInstrumentation
import os
import SwiftUI
import UIKit

// The `taps` eval scenario. TapLab shows UIKit and SwiftUI widgets with and without accessibility
// identifiers, plus blank areas, writes each target's centre to tmp/taplab.json for the harness to
// tap, and marks every action a widget performs with a `tapped` signpost: the element that really
// handled the tap, which the scorer compares with the element InteractionInstrumentation named.

/// Brackets the dispatch of every touch event with a `dispatch` signpost, so xctrace measures
/// the main-thread time a tap costs with and without the instrumentation.
@objc(HNEvalApplication)
final class EvalApplication: UIApplication {
  override func sendEvent(_ event: UIEvent) {
    guard InstrumentsEvalScenario.isEnabled, event.type == .touches, let touches = event.allTouches else {
      super.sendEvent(event)
      return
    }
    let phase = touches.contains { $0.phase == .ended } ? "ended" : touches.contains { $0.phase == .began } ? "began" : "other"
    let id = OSSignpostID(log: InstrumentsEvalScenario.signpostLog)
    os_signpost(.begin, log: InstrumentsEvalScenario.signpostLog, name: "dispatch", signpostID: id, "phase=%{public}@", phase)
    super.sendEvent(event)
    os_signpost(.end, log: InstrumentsEvalScenario.signpostLog, name: "dispatch", signpostID: id)
  }
}

enum TapLab {
  static let layoutFile = "taplab.json"

  struct Target: Codable {
    var name: String
    /// `uikit` or `swiftui`.
    var toolkit: String
    /// The accessibility identifier, when the widget has one.
    var identifier: String?
    /// The visible label, which `app.widget.name` should carry.
    var label: String?
    /// Whether a tap here hits a widget; a blank target expects `app.screen.click`.
    var isWidget: Bool
    var x: Double = 0
    var y: Double = 0
  }

  struct Layout: Codable {
    var scale: Double
    var targets: [Target]
  }

  @MainActor static var targets: [String: Target] = [:]

  static func tapped(_ name: String) {
    os_signpost(.event, log: InstrumentsEvalScenario.signpostLog, name: "tapped", "target=%{public}@", name)
  }

  @MainActor
  static func register(_ target: Target, frame: CGRect) {
    var target = target
    target.x = Double(frame.midX)
    target.y = Double(frame.midY)
    targets[target.name] = target
  }

  @MainActor
  static func writeLayout() -> Int {
    let list = targets.values.sorted { $0.name < $1.name }
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(layoutFile)
    let data = try? JSONEncoder().encode(Layout(scale: Double(UIScreen.main.scale), targets: list))
    try? data?.write(to: url, options: .atomic)
    for target in list {
      InstrumentsEvalScenario.mark("target name=\(target.name) x=\(target.x) y=\(target.y)")
    }
    if !InstrumentsEvalScenario.interactionEnabled {
      InstrumentsEvalScenario.mark("accessibility voiceover=\(UIAccessibility.isVoiceOverRunning) swiftui_nodes=\(swiftUIAccessibilityNodeCount())")
    }
    return list.count
  }

  /// How many accessibility elements the SwiftUI part of TapLab exposes before anything has tapped it,
  /// which says whether SwiftUI builds its accessibility tree without an assistive technology. Only
  /// the arm without the instrumentation asks, so the instrumented arm's first tap still builds it.
  @MainActor
  static func swiftUIAccessibilityNodeCount() -> Int {
    guard let host = hostView else { return -1 }
    var count = 0
    var stack: [NSObject] = [host]
    while let element = stack.popLast(), count < 5000 {
      let children = (element.accessibilityElements as? [NSObject])
        ?? (0 ..< max(0, element.accessibilityElementCount() == NSNotFound ? 0 : element.accessibilityElementCount()))
        .compactMap { element.accessibilityElement(at: $0) as? NSObject }
      count += children.count
      stack.append(contentsOf: children)
    }
    return count
  }

  @MainActor static weak var hostView: UIView?

  static func removeLayout() {
    try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(layoutFile))
  }
}

@MainActor
final class TapLabViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
  private let table = UITableView(frame: .zero, style: .plain)
  private var uikitViews: [(TapLab.Target, UIView)] = []

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground

    let alpha = button("Alpha", identifier: "tap.uikit.alpha")
    let beta = button("Beta", identifier: "tap.uikit.beta")
    let gamma = button("Gamma", identifier: nil)
    let delta = button("Delta", identifier: nil)
    let toggle = UISwitch()
    toggle.accessibilityIdentifier = "tap.uikit.switch"
    toggle.addAction(UIAction { _ in TapLab.tapped("uikit.switch") }, for: [.valueChanged, .touchUpInside])
    let identifiedCard = makeCard("Card", identifier: "tap.uikit.card", target: "uikit.card")
    let plainCard = makeCard("Plain card", identifier: nil, target: "uikit.plaincard")
    let blank = UILabel()
    blank.text = "Blank"
    blank.textAlignment = .center

    table.dataSource = self
    table.delegate = self
    table.register(UITableViewCell.self, forCellReuseIdentifier: "row")
    table.isScrollEnabled = false
    table.rowHeight = 40

    let rows = [row(alpha, beta), row(gamma, delta), row(toggle, identifiedCard), row(plainCard, blank)]
    let stack = UIStackView(arrangedSubviews: rows + [table])
    stack.axis = .vertical
    stack.spacing = 12
    stack.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(stack)

    let host = UIHostingController(rootView: TapLabSwiftUIView())
    addChild(host)
    host.view.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(host.view)
    host.didMove(toParent: self)
    TapLab.hostView = host.view

    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
      stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      table.heightAnchor.constraint(equalToConstant: 120),
      host.view.topAnchor.constraint(equalTo: stack.bottomAnchor, constant: 12),
      host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      host.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
    ])

    uikitViews = [
      (.init(name: "uikit.alpha", toolkit: "uikit", identifier: "tap.uikit.alpha", label: "Alpha", isWidget: true), alpha),
      (.init(name: "uikit.beta", toolkit: "uikit", identifier: "tap.uikit.beta", label: "Beta", isWidget: true), beta),
      (.init(name: "uikit.gamma", toolkit: "uikit", identifier: nil, label: "Gamma", isWidget: true), gamma),
      (.init(name: "uikit.delta", toolkit: "uikit", identifier: nil, label: "Delta", isWidget: true), delta),
      (.init(name: "uikit.switch", toolkit: "uikit", identifier: "tap.uikit.switch", label: nil, isWidget: true), toggle),
      (.init(name: "uikit.card", toolkit: "uikit", identifier: "tap.uikit.card", label: "Card", isWidget: true), identifiedCard),
      (.init(name: "uikit.plaincard", toolkit: "uikit", identifier: nil, label: "Plain card", isWidget: true), plainCard),
      (.init(name: "uikit.blank", toolkit: "uikit", identifier: nil, label: nil, isWidget: false), blank),
    ]
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    for (target, view) in uikitViews {
      TapLab.register(target, frame: view.convert(view.bounds, to: nil))
    }
    for index in 0 ..< 3 {
      let rect = table.convert(table.rectForRow(at: IndexPath(row: index, section: 0)), to: nil)
      TapLab.register(.init(name: "uikit.row\(index)", toolkit: "uikit", identifier: nil, label: "Row \(index)", isWidget: true),
                      frame: rect)
    }
  }

  private func button(_ title: String, identifier: String?) -> UIButton {
    let button = UIButton(configuration: .filled())
    button.setTitle(title, for: .normal)
    button.accessibilityIdentifier = identifier
    let name = "uikit." + title.lowercased()
    button.addAction(UIAction { _ in TapLab.tapped(name) }, for: .touchUpInside)
    return button
  }

  private func makeCard(_ title: String, identifier: String?, target: String) -> UIView {
    let card = UIView()
    card.backgroundColor = .secondarySystemBackground
    card.layer.cornerRadius = 8
    card.accessibilityIdentifier = identifier
    let label = UILabel()
    label.text = title
    label.translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(label)
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: card.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: card.centerYAnchor),
    ])
    card.accessibilityLabel = title
    card.addGestureRecognizer(UITapGestureRecognizer(target: CardTapTarget.shared, action: #selector(CardTapTarget.tapped(_:))))
    CardTapTarget.shared.names[ObjectIdentifier(card)] = target
    return card
  }

  private func row(_ left: UIView, _ right: UIView) -> UIStackView {
    let row = UIStackView(arrangedSubviews: [left, right])
    row.distribution = .fillEqually
    row.spacing = 12
    row.heightAnchor.constraint(equalToConstant: 48).isActive = true
    return row
  }

  func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 3 }

  func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
    var content = cell.defaultContentConfiguration()
    content.text = "Row \(indexPath.row)"
    cell.contentConfiguration = content
    return cell
  }

  func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    TapLab.tapped("uikit.row\(indexPath.row)")
    tableView.deselectRow(at: indexPath, animated: false)
  }
}

@MainActor
final class CardTapTarget: NSObject {
  static let shared = CardTapTarget()
  var names: [ObjectIdentifier: String] = [:]

  @objc func tapped(_ recognizer: UITapGestureRecognizer) {
    guard let view = recognizer.view, let name = names[ObjectIdentifier(view)] else { return }
    TapLab.tapped(name)
  }
}

struct TapLabSwiftUIView: View {
  @State private var isOn = false

  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 12) {
        Button("One") { TapLab.tapped("swiftui.one") }
          .buttonStyle(.borderedProminent)
          .accessibilityIdentifier("tap.swiftui.one")
          .interactionWidget(id: "tap.swiftui.one", name: "One")
          .frame(maxWidth: .infinity)
          .tapTarget(.init(name: "swiftui.one", toolkit: "swiftui", identifier: "tap.swiftui.one", label: "One", isWidget: true))
        Button("Two") { TapLab.tapped("swiftui.two") }
          .buttonStyle(.borderedProminent)
          .frame(maxWidth: .infinity)
          .tapTarget(.init(name: "swiftui.two", toolkit: "swiftui", identifier: nil, label: "Two", isWidget: true))
      }
      HStack(spacing: 12) {
        Toggle("Toggle", isOn: $isOn)
          .labelsHidden()
          .onChange(of: isOn) { _ in TapLab.tapped("swiftui.toggle") }
          .accessibilityIdentifier("tap.swiftui.toggle")
          .interactionWidget(id: "tap.swiftui.toggle", name: "Toggle")
          .tapTarget(.init(name: "swiftui.toggle", toolkit: "swiftui", identifier: "tap.swiftui.toggle", label: "Toggle", isWidget: true))
          .frame(maxWidth: .infinity)
        Text("Gesture card")
          .frame(maxWidth: .infinity, minHeight: 48)
          .background(Color(.secondarySystemBackground))
          .contentShape(Rectangle())
          .onTapGesture { TapLab.tapped("swiftui.card") }
          .accessibilityIdentifier("tap.swiftui.card")
          .interactionWidget(id: "tap.swiftui.card", name: "Gesture card")
          .tapTarget(.init(name: "swiftui.card", toolkit: "swiftui", identifier: "tap.swiftui.card", label: "Gesture card", isWidget: true))
      }
      HStack(spacing: 12) {
        Text("Plain gesture")
          .frame(maxWidth: .infinity, minHeight: 48)
          .background(Color(.secondarySystemBackground))
          .contentShape(Rectangle())
          .onTapGesture { TapLab.tapped("swiftui.plaingesture") }
          .tapTarget(.init(name: "swiftui.plaingesture", toolkit: "swiftui", identifier: nil, label: "Plain gesture", isWidget: true))
        Text("Blank")
          .frame(maxWidth: .infinity, minHeight: 48)
          .tapTarget(.init(name: "swiftui.blank", toolkit: "swiftui", identifier: nil, label: nil, isWidget: false))
      }
      List {
        ForEach(0 ..< 3, id: \.self) { index in
          Button("Item \(index)") { TapLab.tapped("swiftui.item\(index)") }
            .tapTarget(.init(name: "swiftui.item\(index)", toolkit: "swiftui", identifier: nil, label: "Item \(index)", isWidget: true))
        }
      }
      .listStyle(.plain)
      .scrollDisabled(true)
    }
    .padding(.horizontal, 16)
  }
}

private extension View {
  func tapTarget(_ target: TapLab.Target) -> some View {
    background(GeometryReader { proxy in
      Color.clear
        .onAppear { TapLab.register(target, frame: proxy.frame(in: .global)) }
        .onChange(of: proxy.frame(in: .global)) { frame in TapLab.register(target, frame: frame) }
    })
  }
}
