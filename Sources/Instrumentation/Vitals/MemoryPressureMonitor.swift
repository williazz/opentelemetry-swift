/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Dispatch
import Foundation
import InstrumentationSemanticConventions
import OpenTelemetryApi
#if canImport(UIKit) && !os(watchOS)
  import UIKit
#endif

/// Emits a `device.memory.pressure` event when the system tells the app memory is short: each UIKit memory warning,
/// and each change of the system's memory pressure level that Dispatch reports.
///
/// Each event carries the footprint and, where the system has one, what is left of the app's memory limit, read when
/// the event happens rather than taken from the cached readings.
final class MemoryPressureMonitor: @unchecked Sendable {
  static let instrumentationScope = "io.opentelemetry.vitals"
  static let eventName = "device.memory.pressure"

  enum Level: String {
    case normal
    case warning
    case critical
  }

  enum Source: String {
    case memoryWarning = "memory_warning"
    case system
  }

  private static let lock = NSLock()
  nonisolated(unsafe) private static var shared: MemoryPressureMonitor?

  /// Starts the process's one monitor; later calls do nothing.
  static func startOnce() {
    lock.withLock {
      guard shared == nil else { return }
      let monitor = MemoryPressureMonitor(processReader: SystemProcessReader())
      monitor.start()
      shared = monitor
    }
  }

  private let processReader: ProcessReader
  private let notificationCenter: NotificationCenter
  private let now: @Sendable () -> Date
  private let queue = DispatchQueue(label: "io.opentelemetry.vitals.memory-pressure", qos: .utility)
  private var pressureSource: DispatchSourceMemoryPressure?
  private var observer: NSObjectProtocol?

  init(processReader: ProcessReader,
       notificationCenter: NotificationCenter = .default,
       now: @escaping @Sendable () -> Date = { Date() }) {
    self.processReader = processReader
    self.notificationCenter = notificationCenter
    self.now = now
  }

  func start() {
    #if canImport(UIKit) && !os(watchOS)
      // A nil queue runs the block on the posting thread, the main thread, as UIKit posts it.
      observer = notificationCenter.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                object: nil,
                                                queue: nil) { [weak self] _ in
        self?.record(level: .warning, source: .memoryWarning)
      }
    #endif
    let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: queue)
    source.setEventHandler { [weak self, weak source] in
      guard let self, let event = source?.data else { return }
      record(level: Self.level(of: event), source: .system)
    }
    source.activate()
    pressureSource = source
  }

  static func level(of event: DispatchSource.MemoryPressureEvent) -> Level {
    if event.contains(.critical) { return .critical }
    if event.contains(.warning) { return .warning }
    return .normal
  }

  func record(level: Level, source: Source) {
    let time = now()
    typealias Device = FederatedSemanticConventions.Device
    typealias Process = FederatedSemanticConventions.Process
    var attributes: [String: AttributeValue] = [
      Device.memoryPressureLevel.rawValue: .string(level.rawValue),
      Device.memoryPressureSource.rawValue: .string(source.rawValue)
    ]
    if let footprint = processReader.memoryFootprint() {
      attributes[Process.memoryUsage.rawValue] = .int(Int(clamping: footprint))
    }
    if let available = processReader.memoryAvailable() {
      attributes[Process.memoryAvailable.rawValue] = .int(Int(clamping: available))
    }
    OpenTelemetry.instance.loggerProvider
      .get(instrumentationScopeName: Self.instrumentationScope)
      .logRecordBuilder()
      .setEventName(Self.eventName)
      .setTimestamp(time)
      .setSeverity(level == .normal ? .info : .warn)
      .setAttributes(attributes)
      .emit()
  }
}
