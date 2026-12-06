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
  public static let snapshotEvent = "app.replay.snapshot"
  /// The change since the previous record of the same session, plus touches.
  public static let mutationEvent = "app.replay.mutation"
  /// An image, sent once per session and referenced from wireframes by its identifier.
  public static let resourceEvent = "app.replay.resource"

  /// The body format, `wireframe`.
  public static let formatAttribute = "app.replay.format"
  /// The body format version, an integer.
  public static let versionAttribute = "app.replay.version"
  /// The record's position in its session's replay, from 0. A gap means a lost record.
  public static let sequenceAttribute = "app.replay.sequence"

  public static let format = "wireframe"
}
