/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// A completed tap, resolved on the main thread and emitted later.
struct Tap: Sendable, Equatable {
  /// When the finger lifted.
  var timestamp: Date
  /// The lift point in absolute screen pixels.
  var x: Int
  var y: Int
  /// The tapped widget, when one was identified.
  var widget: Widget?
  /// The type name of the view controller that owns the tapped view.
  var screenId: String?
}

struct Widget: Sendable, Equatable {
  var id: String
  var name: String?
}
