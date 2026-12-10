/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if os(iOS)
  import SwiftUI
  import UIKit

  public extension View {
    /// Names this view for `InteractionInstrumentation`: a tap inside it becomes `app.widget.click`
    /// with `id` as `app.widget.id` and `name` as `app.widget.name`.
    ///
    /// SwiftUI keeps `accessibilityIdentifier(_:)` out of reach until an assistive technology runs,
    /// so a SwiftUI view gets a widget identity only through this modifier.
    func interactionWidget(id: String, name: String? = nil) -> some View {
      background(InteractionWidgetMarker(id: id, name: name))
    }
  }

  struct InteractionWidgetMarker: UIViewRepresentable {
    let id: String
    let name: String?

    func makeUIView(context: Context) -> WidgetMarkerView {
      let view = WidgetMarkerView()
      view.isUserInteractionEnabled = false
      view.isAccessibilityElement = false
      return view
    }

    func updateUIView(_ view: WidgetMarkerView, context: Context) {
      view.widget = Widget(id: id, name: name)
    }
  }

  /// An invisible view behind a marked SwiftUI view that holds the widget's identity and frame.
  final class WidgetMarkerView: UIView {
    var widget = Widget(id: "", name: nil)

    @MainActor static let live = NSHashTable<WidgetMarkerView>.weakObjects()

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if window == nil {
        Self.live.remove(self)
      } else {
        Self.live.add(self)
      }
    }

    /// The smallest marked widget in `window` under `point`, in window coordinates.
    static func widget(in window: UIWindow, at point: CGPoint) -> Widget? {
      var best: (widget: Widget, area: CGFloat)?
      for marker in live.allObjects where marker.window === window && !marker.isHidden {
        let frame = marker.convert(marker.bounds, to: nil)
        guard frame.contains(point), !marker.widget.id.isEmpty else { continue }
        let area = frame.width * frame.height
        if best == nil || area < best!.area {
          best = (marker.widget, area)
        }
      }
      return best?.widget
    }
  }
#endif
