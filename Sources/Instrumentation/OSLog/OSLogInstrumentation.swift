/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
import OSLog
#if canImport(UIKit) && !os(watchOS)
  import UIKit
#endif

/// Which unified log entries `OSLogInstrumentation` exports, and how many.
public struct OSLogBridgeConfig: Sendable {
  /// The lowest level exported. Entries below it are never read.
  public let minimumLevel: OSLogEntryLog.Level

  /// How many entries are exported as they are found before the limit applies.
  public let burst: Int

  /// Seconds until one more entry can be exported. Entries over the limit are dropped and counted on the next
  /// exported record.
  public let interval: TimeInterval

  /// A burst under 1 counts as 1, and a negative or undefined interval as 0, which exports every entry.
  public init(minimumLevel: OSLogEntryLog.Level = .error, burst: Int = 20, interval: TimeInterval = 4) {
    self.minimumLevel = minimumLevel
    self.burst = max(burst, 1)
    self.interval = interval > 0 ? interval : 0
  }
}

/// Exports the process's own unified log entries (`os_log`, `Logger`, `NSLog`) as OpenTelemetry log records.
///
/// Entries come from `OSLogStore(scope: .currentProcessIdentifier)`, read every 10 seconds and when the app leaves
/// the foreground. Each record keeps the entry's own time, level, subsystem, category and composed message; the
/// unified logging system has already redacted every private argument to `<private>`.
///
/// ```swift
/// OSLogInstrumentation.install()
/// ```
public final class OSLogInstrumentation: @unchecked Sendable {
  public static let instrumentationScopeName = "io.opentelemetry.oslog"
  public static let subsystem = "ios.log.subsystem"
  public static let category = "ios.log.category"
  public static let sender = "ios.log.sender"
  public static let dropped = "ios.log.dropped"

  static let pollInterval: TimeInterval = 10
  static let maxBodyBytes = 512

  private static let installLock = NSLock()
  private nonisolated(unsafe) static var installed: OSLogInstrumentation?

  private let configuration: OSLogBridgeConfig
  private let loggerProvider: LoggerProvider?
  private let queue = DispatchQueue(label: "io.opentelemetry.oslog", qos: .utility)
  private let predicateTypes: [UInt8]
  private var store: OSLogStore?
  private var timer: DispatchSourceTimer?
  private var limiter: OSLogRateLimiter
  private var cursor: Date
  private var keysAtCursor: Set<String> = []
  private var droppedSinceLastRecord = 0
  private var observers: [NSObjectProtocol] = []

  /// Starts exporting log entries, once per process; later calls do nothing.
  ///
  /// The first read starts at the process's launch, so entries logged before `install` are exported too.
  ///
  /// - Parameters:
  ///   - configuration: The level and the rate limit.
  ///   - loggerProvider: The provider to emit with. Defaults to the global one, read at each record.
  @discardableResult
  public static func install(configuration: OSLogBridgeConfig = OSLogBridgeConfig(),
                             loggerProvider: LoggerProvider? = nil) -> OSLogInstrumentation {
    installLock.withLock {
      if let installed {
        return installed
      }
      let instrumentation = OSLogInstrumentation(configuration: configuration,
                                                 loggerProvider: loggerProvider,
                                                 start: processStartDate() ?? Date())
      instrumentation.start()
      installed = instrumentation
      return instrumentation
    }
  }

  init(configuration: OSLogBridgeConfig, loggerProvider: LoggerProvider?, start: Date) {
    self.configuration = configuration
    self.loggerProvider = loggerProvider
    predicateTypes = Self.messageTypes(atOrAbove: configuration.minimumLevel)
    limiter = OSLogRateLimiter(burst: configuration.burst, interval: configuration.interval)
    cursor = start
  }

  private func start() {
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + Self.pollInterval, repeating: Self.pollInterval, leeway: .seconds(2))
    timer.setEventHandler { [weak self] in self?.poll() }
    timer.resume()
    self.timer = timer
    #if canImport(UIKit) && !os(watchOS)
      let names = [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification]
      observers = names.map { name in
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
          self?.queue.async { self?.poll() }
        }
      }
    #endif
  }

  /// Reads and exports every entry since the last read. Runs on `queue`.
  func poll() {
    dispatchPrecondition(condition: .onQueue(queue))
    do {
      let store = try self.store ?? OSLogStore(scope: .currentProcessIdentifier)
      self.store = store
      let predicate = NSPredicate(format: "messageType IN %@ AND date >= %@", predicateTypes, cursor as NSDate)
      var newest = cursor
      var keysAtNewest = keysAtCursor
      for case let entry as OSLogEntryLog in try store.getEntries(matching: predicate) {
        let key = "\(entry.date.timeIntervalSinceReferenceDate)|\(entry.threadIdentifier)|\(entry.formatString)"
        if entry.date == cursor, keysAtCursor.contains(key) {
          continue
        }
        if entry.date > newest {
          newest = entry.date
          keysAtNewest = []
        }
        if entry.date == newest {
          keysAtNewest.insert(key)
        }
        export(entry)
      }
      cursor = newest
      keysAtCursor = keysAtNewest
    } catch {
      store = nil
    }
  }

  private func export(_ entry: OSLogEntryLog) {
    guard limiter.take(now: DispatchTime.now().uptimeNanoseconds) else {
      droppedSinceLastRecord += 1
      return
    }
    var attributes: [String: AttributeValue] = [
      Self.sender: .string(entry.sender),
      "thread.id": .int(Int(truncatingIfNeeded: entry.threadIdentifier))
    ]
    if !entry.subsystem.isEmpty {
      attributes[Self.subsystem] = .string(entry.subsystem)
    }
    if !entry.category.isEmpty {
      attributes[Self.category] = .string(entry.category)
    }
    if droppedSinceLastRecord > 0 {
      attributes[Self.dropped] = .int(droppedSinceLastRecord)
      droppedSinceLastRecord = 0
    }
    (loggerProvider ?? OpenTelemetry.instance.loggerProvider)
      .get(instrumentationScopeName: Self.instrumentationScopeName)
      .logRecordBuilder()
      .setTimestamp(entry.date)
      .setObservedTimestamp(Date())
      .setSeverity(Self.severity(of: entry.level))
      .setBody(.string(Self.truncated(entry.composedMessage, toUTF8Bytes: Self.maxBodyBytes)))
      .setAttributes(attributes)
      .emit()
  }

  /// `messageType` values in the store's predicates: default 0, info 1, debug 2, error 16, fault 17.
  static func messageTypes(atOrAbove level: OSLogEntryLog.Level) -> [UInt8] {
    switch level {
    case .fault: return [17]
    case .error: return [16, 17]
    case .notice: return [0, 16, 17]
    case .info: return [0, 1, 16, 17]
    default: return [0, 1, 2, 16, 17]
    }
  }

  static func severity(of level: OSLogEntryLog.Level) -> Severity {
    switch level {
    case .fault: return .error3
    case .error: return .error
    case .notice: return .info2
    case .info: return .info
    case .debug: return .debug
    default: return .info2
    }
  }

  static func truncated(_ text: String, toUTF8Bytes limit: Int) -> String {
    guard text.utf8.count > limit else { return text }
    var bytes = 0
    var scalars = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      let size = String(scalar).utf8.count
      guard bytes + size <= limit - 3 else { break }
      bytes += size
      scalars.append(scalar)
    }
    return String(scalars) + "…"
  }

  private static func processStartDate() -> Date? {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return nil }
    let start = info.kp_proc.p_starttime
    return Date(timeIntervalSince1970: TimeInterval(start.tv_sec) + TimeInterval(start.tv_usec) / 1e6)
  }
}

/// A token bucket: `burst` tokens, one more every `interval` seconds.
struct OSLogRateLimiter {
  private let burst: Double
  private let intervalNanoseconds: Double
  private var tokens: Double
  private var updated: UInt64?

  init(burst: Int, interval: TimeInterval) {
    self.burst = Double(burst)
    intervalNanoseconds = interval * 1e9
    tokens = Double(burst)
  }

  mutating func take(now: UInt64) -> Bool {
    if intervalNanoseconds == 0 {
      return true
    }
    if let updated {
      tokens = min(burst, tokens + Double(now &- updated) / intervalNanoseconds)
    }
    updated = now
    guard tokens >= 1 else { return false }
    tokens -= 1
    return true
  }
}
