/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import InstrumentationSemanticConventions
import OpenTelemetryApi

/// Turns a closed `JankWindow` into OpenTelemetry `app.jank` log events, on the watchdog thread:
/// one for slow frames and one for frozen frames, each only if there were any, as OpenTelemetry
/// Android reports its two thresholds.
struct JankRecorder {
  static let eventName = "app.jank"

  let scope: String
  let isTraced: () -> Bool
  let recordsHangsWhileTraced: Bool

  /// Read per record, so a `LoggerProvider` registered after the instrumentation was installed
  /// still receives jank.
  var logger: Logger {
    OpenTelemetry.instance.loggerProvider.get(instrumentationScopeName: scope)
  }

  func record(_ jank: Jank, end: Date = Date()) {
    // A debugger stopping the main thread holds every frame back.
    guard recordsHangsWhileTraced || !isTraced() else {
      return
    }
    typealias App = SemanticConventions.App
    typealias Ios = FederatedSemanticConventions.Ios
    if jank.slowFrameCount > 0 {
      var attributes: [String: AttributeValue] = [
        App.jankFrameCount.rawValue: .int(jank.slowFrameCount),
        App.jankThreshold.rawValue: .double(jank.slowThreshold),
        App.jankPeriod.rawValue: .double(jank.period),
        Ios.jankHitchTime.rawValue: .double(jank.hitchTime),
        Ios.jankMaxHitchTime.rawValue: .double(jank.maxHitchTime),
        Ios.jankMissedFrameCount.rawValue: .int(jank.missedFrameCount),
        Ios.jankCommitHitchCount.rawValue: .int(jank.commitHitchCount),
        Ios.uiUpdateCount.rawValue: .int(jank.updateCount),
        Ios.uiUpdateCommitTime.rawValue: .double(jank.commitTime),
      ]
      if jank.refreshInterval.isFinite {
        attributes[Ios.displayRefreshRate.rawValue] = .double((1 / jank.refreshInterval).rounded())
      }
      emit(attributes, end: end)
    }
    if jank.frozenFrameCount > 0 {
      emit([
        App.jankFrameCount.rawValue: .int(jank.frozenFrameCount),
        App.jankThreshold.rawValue: .double(JankWindow.frozenThreshold),
        App.jankPeriod.rawValue: .double(jank.period),
      ], end: end)
    }
  }

  private func emit(_ attributes: [String: AttributeValue], end: Date) {
    logger.logRecordBuilder()
      .setEventName(Self.eventName)
      .setTimestamp(end)
      .setAttributes(attributes)
      .emit()
  }
}
