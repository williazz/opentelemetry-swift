/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Which attributes `InteractionInstrumentation` adds to the click events it emits.
///
/// The defaults follow the requirement levels of the client-side semantic conventions: attributes
/// they mark opt-in stay off until you turn them on.
public struct InteractionConfiguration: Sendable {
  /// Whether `app.widget.click` carries `app.widget.name`, the widget's accessibility label.
  /// Off by default: the label is usually the widget's visible text.
  public var capturesWidgetName: Bool
  /// Whether `app.widget.click` carries `app.screen.coordinate.x` and `.y`. Off by default:
  /// exact tap positions on a custom PIN pad or keypad give its code away.
  public var capturesCoordinates: Bool
  /// Whether a tap that lands on no widget is emitted as `app.screen.click`, which always carries
  /// coordinates. Off by default, for the same reason as `capturesCoordinates`.
  public var capturesScreenClicks: Bool
  /// How far, in points, a touch may move between touch-down and touch-up and still count as a tap.
  public var tapSlop: Double

  public init(capturesWidgetName: Bool = false,
              capturesCoordinates: Bool = false,
              capturesScreenClicks: Bool = false,
              tapSlop: Double = 10) {
    self.capturesWidgetName = capturesWidgetName
    self.capturesCoordinates = capturesCoordinates
    self.capturesScreenClicks = capturesScreenClicks
    self.tapSlop = tapSlop
  }
}
