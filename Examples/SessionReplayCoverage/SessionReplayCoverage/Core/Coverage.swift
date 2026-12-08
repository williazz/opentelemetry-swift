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
