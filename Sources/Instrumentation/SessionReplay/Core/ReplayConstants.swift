/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Names of the log records and attributes session replay emits.
public enum ReplayConstants {
  /// The instrumentation scope of every replay record.
  public static let instrumentationScope = "io.opentelemetry.sessionreplay"

  /// A full frame: every wireframe on screen.
  public static let snapshotEvent = "session.replay.snapshot"
  /// The change since the previous record of the same session, plus touches.
  public static let mutationEvent = "session.replay.mutation"
  /// An image, sent once per session and referenced from wireframes by its identifier.
  public static let resourceEvent = "session.replay.resource"
  /// rrweb events from the page in one web view, which the web view's placeholder wireframe names.
  public static let webEvent = "session.replay.web"

  /// The body format, `wireframe`.
  public static let formatAttribute = "session.replay.format"
  /// The body format version, an integer.
  public static let versionAttribute = "session.replay.version"
  /// The record's position in its session's replay, from 0. A gap means a lost record.
  public static let sequenceAttribute = "session.replay.sequence"

  public static let format = "wireframe"
  /// The body format of `session.replay.web` records.
  public static let webFormat = "rrweb"

  /// A tap anywhere in the app, as the client-side semantic conventions define it.
  public static let screenClickEvent = "app.screen.click"
  /// A tap on a view that has an accessibility identifier, as the client-side semantic conventions define it.
  public static let widgetClickEvent = "app.widget.click"

  /// The notification the Screen instrumentation posts when the current screen changes; its object
  /// is the new screen name. Replay reads it by name so it doesn't depend on that module.
  public static let screenChangeNotification = Notification.Name("ScreenTracker.ScreenChange")
}
