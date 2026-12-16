/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import InstrumentationSemanticConventions
import OpenTelemetryApi

/// Turns a window of main run loop passes into a `device.runloop` log event, on the watchdog
/// thread.
struct RunLoopRecorder {
  static let eventName = "device.runloop"

  let scope: String
  let isTraced: () -> Bool
  let recordsHangsWhileTraced: Bool

  var logger: Logger {
    OpenTelemetry.instance.loggerProvider.get(instrumentationScopeName: scope)
  }

  func record(_ summary: RunLoopWindow.Summary) {
    // A debugger stopping the main thread would make every resume a long pass.
    guard recordsHangsWhileTraced || !isTraced() else {
      return
    }
    typealias Device = FederatedSemanticConventions.Device
    let attributes: [String: AttributeValue] = [
      Device.runloopPeriod.rawValue: .double(summary.period),
      Device.runloopPassCount.rawValue: .int(summary.passCount),
      Device.runloopBusyTime.rawValue: .double(summary.busyTime),
      Device.runloopMaxPassDuration.rawValue: .double(summary.maxPassDuration),
      Device.runloopPassDurationBounds.rawValue: .array(AttributeArray(values: RunLoopWindow.bounds.map { .double($0) })),
      Device.runloopPassDurationCounts.rawValue: .array(AttributeArray(values: summary.bucketCounts.map { .int($0) })),
    ]
    logger.logRecordBuilder()
      .setEventName(Self.eventName)
      .setTimestamp(summary.start)
      .setAttributes(attributes)
      .emit()
  }
}
