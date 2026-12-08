/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import OpenTelemetryApi
import SwiftUI
import UIKit

/// The scoring ground truth: where each sampled component is on screen, sent as `coverage.component`
/// log events beside the replay records. Region ids are `<inventory component>#<variant>`.
@MainActor
enum Coverage {
  private final class WeakView { weak var view: UIView?; init(_ view: UIView) { self.view = view } }
  private static var views: [(id: String, ref: WeakView)] = []
  private static var rects: [String: CGRect] = [:]
  private static var swiftUIFrames: [String: CGRect] = [:]

  private static let logger = OpenTelemetry.instance.loggerProvider
    .loggerBuilder(instrumentationScopeName: "io.opentelemetry.sessionreplay.coverage").build()

  /// Marks a UIKit view as the region of `id`. The region follows the view while it is in a window.
  static func mark(_ view: UIView, _ id: String) {
    views.removeAll { $0.id == id || $0.ref.view == nil }
    views.append((id, WeakView(view)))
  }

  /// Marks a fixed rect in window points, for system UI with no view of ours, such as the keyboard.
  static func mark(rect: CGRect?, _ id: String) {
    rects[id] = rect
  }

  static func setSwiftUIFrame(_ rect: CGRect?, _ id: String) {
    swiftUIFrames[id] = rect
  }

  /// Forgets every region, when the tour leaves a screen.
  static func reset() {
    views.removeAll()
    rects.removeAll()
    swiftUIFrames.removeAll()
  }

  /// The visible regions now, in window points of the app's key scene.
  static func regions() -> [(id: String, frame: CGRect)] {
    var out: [(String, CGRect)] = []
    for entry in views {
      guard let view = entry.ref.view, let window = view.window, isVisible(view) else { continue }
      let frame = view.convert(view.bounds, to: window)
      out.append((entry.id, window.convert(frame, to: nil)))
    }
    for (id, rect) in rects { out.append((id, rect)) }
    for (id, rect) in swiftUIFrames where rect.width > 0 && rect.height > 0 { out.append((id, rect)) }
    return out.sorted { $0.0 < $1.0 }
  }

  private static func isVisible(_ view: UIView) -> Bool {
    var current: UIView? = view
    while let v = current {
      if v.isHidden || v.alpha < 0.01 { return false }
      current = v.superview
    }
    return true
  }

  /// Emits the catalog once as a `coverage.catalog` event, so a run's logs say what the tour holds.
  static func emitCatalog() {
    logger.logRecordBuilder()
      .setEventName("coverage.catalog")
      .setBody(.string(Catalog.json()))
      .emit()
  }

  /// Emits one `coverage.component` event: the screen, the state, the phase (`enter` or
  /// `settled`) and every visible region as `[x, y, w, h]` in screen points.
  static func emit(screen: String, family: String, state: String, stateIndex: Int, phase: String) {
    let bounds = UIScreen.main.bounds
    let body: [String: Any] = [
      "screen": screen, "family": family, "state": state, "si": stateIndex, "phase": phase,
      "ts": Int64(Date().timeIntervalSince1970 * 1000),
      "vp": [Double(bounds.width), Double(bounds.height)],
      "regions": regions().map { ["id": $0.id, "f": [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height].map { (Double($0) * 10).rounded() / 10 }] },
    ]
    let data = try! JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    logger.logRecordBuilder()
      .setEventName("coverage.component")
      .setBody(.string(String(decoding: data, as: UTF8.self)))
      .emit()
    if phase == "settled" { emitLayers(screen: screen, state: state) }
  }

  private static let probedScreens: Set<String> = [
    "uikit.presentation.alert", "uikit.graphics.blur", "swiftui.presentation.alert", "uikit.graphics.layer",
    "swiftui.graphics.shadow-blur-mask", "swiftui.collections.layering", "swiftui.styles.glass", "uikit.images.contentmode",
    "swiftui.presentation.confirmation-dialog", "swiftui.navigation.toolbar", "uikit.presentation.popover", "uikit.controls.button-glass",
    "uikit.graphics.glass",
  ]

  private static func emitLayers(screen: String, state: String) {
    guard probedScreens.contains(screen) else { return }
    var lines: [String] = ["\(screen) \(state)"]
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).filter { !$0.isHidden }
    for w in windows {
      lines.append("window \(NSStringFromClass(type(of: w))) level=\(w.windowLevel.rawValue)")
      dumpLayer(w.layer, root: w.layer, depth: 0, into: &lines)
    }
    var part = 0
    var chunk = ""
    func flush() {
      logger.logRecordBuilder().setEventName("coverage.layers")
        .setBody(.string("\(screen)|\(state)|\(part)\n" + chunk)).emit()
      part += 1
      chunk = ""
    }
    for l in lines {
      if chunk.utf8.count + l.utf8.count > 60000 { flush() }
      chunk += l + "\n"
    }
    flush()
  }

  private static func hex(_ c: CGColor?) -> String {
    guard let c, let rgb = c.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil),
          let p = rgb.components, p.count >= 4 else { return c == nil ? "-" : "?" }
    return p.map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
  }

  private static func rect(_ f: CGRect) -> String { String(format: "[%.1f %.1f %.1f %.1f]", f.minX, f.minY, f.width, f.height) }

  private static let filterKeys = ["inputValues", "inputAmount", "inputRadius", "inputColor", "inputColorMatrix"]

  private static func filters(_ list: [Any]?) -> String {
    (list ?? []).compactMap { $0 as? NSObject }.map { o in
      var s = (o.value(forKey: "name") as? String) ?? "?"
      for k in filterKeys {
        guard let v = o.value(forKey: k) else { continue }
        if let value = v as? NSValue, k == "inputColorMatrix" {
          var floats = [Float](repeating: 0, count: 20)
          floats.withUnsafeMutableBytes { value.getValue($0.baseAddress!, size: 80) }
          s += " \(k)=" + floats.map { String(format: "%.3f", $0) }.joined(separator: ",")
        } else {
          s += " \(k)=\("\(v)".replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: " ", with: ""))"
        }
      }
      return s
    }.joined(separator: "; ")
  }

  private static func dumpLayer(_ layer: CALayer, root: CALayer, depth: Int, into lines: inout [String]) {
    guard depth < 60, lines.count < 6000 else { return }
    let l = layer.presentation() ?? layer
    var line = String(repeating: " ", count: depth) + NSStringFromClass(type(of: layer))
    if let v = layer.delegate as? UIView {
      line += " <\(NSStringFromClass(type(of: v)))>"
      if v.traitCollection.userInterfaceStyle == .dark { line += " DARK" }
    }
    line += " f=" + rect(l.convert(l.bounds, to: root.presentation() ?? root))
    if let bg = layer.backgroundColor { line += " bg=" + hex(bg) }
    if layer.cornerRadius > 0 { line += String(format: " cr=%.1f", layer.cornerRadius) }
    if layer.opacity < 1 { line += String(format: " op=%.2f", layer.opacity) }
    if layer.zPosition != 0 { line += String(format: " z=%.1f", layer.zPosition) }
    if let portal = layer as? NSObject, NSStringFromClass(type(of: layer)).contains("Portal"),
       let source = portal.value(forKey: "sourceLayer") as? CALayer {
      line += " portal=\(NSStringFromClass(type(of: source)))<\((source.delegate as? UIView).map { NSStringFromClass(type(of: $0)) } ?? "")>" + rect(source.convert(source.bounds, to: root))
    }
    if layer.isHidden { line += " hidden" }
    if layer.masksToBounds { line += " clips" }
    if layer.borderWidth > 0 { line += String(format: " border=%.1f/", layer.borderWidth) + hex(layer.borderColor) }
    if layer.shadowOpacity > 0 { line += String(format: " shadow=%.2f/%.1f", layer.shadowOpacity, layer.shadowRadius) }
    if let m = layer.mask {
      line += " mask=\(NSStringFromClass(type(of: m)))" + rect(m.frame)
      if let s = m as? CAShapeLayer, let p = s.path { line += " maskpath=" + rect(p.boundingBox) + " rule=\(s.fillRule.rawValue)" }
    }
    let f = filters(layer.filters)
    if !f.isEmpty { line += " filters={\(f)}" }
    if let cf = layer.compositingFilter { line += " comp=\(cf)" }
    if let s = layer as? CAShapeLayer, let p = s.path { line += " path=" + rect(p.boundingBox) + " fill=" + hex(s.fillColor) + " rule=\(s.fillRule.rawValue)" }
    if let c = layer.contents { line += " contents=\(CFCopyTypeIDDescription(CFGetTypeID(c as CFTypeRef)) as String)" }
    if let v = layer.delegate as? UIView, layer.backgroundColor == nil, let bg = v.backgroundColor { line += " vbg=" + hex(bg.cgColor) }
    if let v = layer.delegate as? UILabel { line += " text=\((v.text ?? "").prefix(16)) color=" + hex(v.textColor.cgColor) }
    lines.append(line)
    if let m = layer.mask {
      lines.append(String(repeating: " ", count: depth + 1) + "[mask]")
      dumpLayer(m, root: root, depth: depth + 2, into: &lines)
    }
    for s in layer.sublayers ?? [] { dumpLayer(s, root: root, depth: depth + 1, into: &lines) }
  }
}

extension View {
  /// Marks this SwiftUI view as the region of `id`, from its frame in the global space.
  func coverage(_ id: String) -> some View {
    onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rect in
      Coverage.setSwiftUIFrame(rect, id)
    }
    .onDisappear { Coverage.setSwiftUIFrame(nil, id) }
  }
}

extension UIView {
  /// Marks this view as the region of `id` and returns it, for use in builders.
  @discardableResult
  func coverage(_ id: String) -> Self {
    Coverage.mark(self, id)
    return self
  }
}
