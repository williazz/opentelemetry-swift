/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// Turns taps into `app.widget.click` and `app.screen.click` events.
/// Unchecked because `Logger` isn't declared `Sendable`, though the SDK's loggers are thread-safe.
struct TapEmitter: @unchecked Sendable {
  // Event names from the client-side semantic conventions; OpenTelemetryApi defines no constants for events.
  static let widgetClickEvent = "app.widget.click"
  static let screenClickEvent = "app.screen.click"

  let logger: any Logger
  let configuration: InteractionConfiguration

  func emit(_ tap: Tap) {
    guard let (name, attributes) = event(for: tap) else { return }
    logger.logRecordBuilder()
      .setEventName(name)
      .setTimestamp(tap.timestamp)
      .setAttributes(attributes)
      .emit()
  }

  func event(for tap: Tap) -> (String, [String: AttributeValue])? {
    var attributes: [String: AttributeValue] = [:]
    let name: String
    if let widget = tap.widget {
      name = Self.widgetClickEvent
      attributes[SemanticConventions.App.widgetId.rawValue] = .string(widget.id)
      if configuration.capturesWidgetName, let widgetName = widget.name, !widgetName.isEmpty {
        attributes[SemanticConventions.App.widgetName.rawValue] = .string(widgetName)
      }
      if configuration.capturesCoordinates {
        addCoordinates(of: tap, to: &attributes)
      }
    } else {
      guard configuration.capturesScreenClicks else { return nil }
      name = Self.screenClickEvent
      addCoordinates(of: tap, to: &attributes)
    }
    if let screenId = tap.screenId {
      attributes[SemanticConventions.App.screenId.rawValue] = .string(screenId)
    }
    return (name, attributes)
  }

  private func addCoordinates(of tap: Tap, to attributes: inout [String: AttributeValue]) {
    attributes[SemanticConventions.App.screenCoordinateX.rawValue] = .int(tap.x)
    attributes[SemanticConventions.App.screenCoordinateY.rawValue] = .int(tap.y)
  }
}
