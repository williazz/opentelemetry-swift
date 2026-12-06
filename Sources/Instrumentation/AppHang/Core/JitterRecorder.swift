/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import InstrumentationSemanticConventions
import OpenTelemetryApi

/// Turns jitter into a `device.jitter` log event, on the watchdog thread.
struct JitterRecorder {
  static let eventName = "device.jitter"

  let scope: String
  let isTraced: () -> Bool
  let recordsHangsWhileTraced: Bool

  /// Read per record, so a `LoggerProvider` registered after the instrumentation was installed
  /// still receives jitter.
  var logger: Logger {
    OpenTelemetry.instance.loggerProvider.get(instrumentationScopeName: scope)
  }

  func record(_ jitter: HangDetector.Jitter) {
    // A debugger stepping through code keeps the main thread busy in short passes too.
    guard recordsHangsWhileTraced || !isTraced() else {
      return
    }
    typealias Device = FederatedSemanticConventions.Device
    logger.logRecordBuilder()
      .setEventName(Self.eventName)
      .setTimestamp(jitter.end)
      .setAttributes([
        Device.jitterBusyTime.rawValue: .double(jitter.busyTime),
        Device.jitterPassCount.rawValue: .int(jitter.passCount),
        Device.jitterBusyRateThreshold.rawValue: .double(jitter.busyRate),
        Device.jitterPeriod.rawValue: .double(jitter.period),
      ])
      .emit()
  }
}
