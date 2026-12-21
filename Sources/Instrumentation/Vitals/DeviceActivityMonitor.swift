/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import InstrumentationSemanticConventions
import OpenTelemetryApi

#if os(iOS) || os(visionOS)
  import UIKit
#endif

/// Reports how the device and the process are doing between telemetry: a `device.activity` event
/// a minute with system CPU load, the process's threads, system calls and ports, and
/// `device.thermal` and `device.power` events when the thermal state, Low Power Mode or the
/// battery's charging state change.
///
/// One monitor runs per process. The Vitals processors start it when they are created, so an
/// app that registers them gets it with nothing more to call. The minute timer has a five-second
/// leeway, so the system can fold its wake into others, and it doesn't fire while the app is
/// suspended. A window the app leaves the foreground in is reported when it leaves.
final class DeviceActivityMonitor: @unchecked Sendable {
  static let scope = "io.opentelemetry.vitals"
  static let activityEventName = "device.activity"
  static let thermalEventName = "device.thermal"
  static let powerEventName = "device.power"

  static let shared = DeviceActivityMonitor()

  struct Settings {
    var period: TimeInterval = 60
    /// A window longer than this spans a suspension, so it is dropped rather than averaged.
    var longestWindow: TimeInterval = 150
    /// How long after starting the first state events wait, so a `LoggerProvider` registered
    /// after the processors that started the monitor still receives them.
    var initialStateDelay: TimeInterval = 5
    var reportedThreads = 8
  }

  private let settings: Settings
  private let queue = DispatchQueue(label: "io.opentelemetry.vitals.activity", qos: .utility)
  private let lock = NSLock()
  private var isStarted = false

  // Only touched on `queue`.
  private var timer: DispatchSourceTimer?
  private var observers: [NSObjectProtocol] = []
  private var windowStart = Date()
  private var windowStartUptime: UInt64 = 0
  private var cpuTicks: DeviceActivityReader.CPUTicks?
  private var processCPUTime: UInt64?
  private var taskEvents: DeviceActivityReader.TaskEvents?
  private var threadCPUTimes: [UInt64: UInt64] = [:]
  private var thermalState: ProcessInfo.ThermalState?
  private var power: (lowPowerMode: Bool, batteryState: String?)?
  private var mainThreadID: UInt64?

  init(settings: Settings = Settings()) {
    self.settings = settings
  }

  var logger: Logger {
    OpenTelemetry.instance.loggerProvider.get(instrumentationScopeName: Self.scope)
  }

  /// Starts the monitor once; later calls do nothing.
  func start() {
    let isFirst = lock.withLock { () -> Bool in
      defer { isStarted = true }
      return !isStarted
    }
    guard isFirst else {
      return
    }
    queue.async { self.startOnQueue() }
  }

  private func startOnQueue() {
    DispatchQueue.main.async {
      let identifier = Device.currentThreadID
      self.queue.async { self.mainThreadID = identifier }
    }
    resetWindow()
    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + settings.period, repeating: settings.period, leeway: .seconds(5))
    timer.setEventHandler { [weak self] in self?.reportActivity() }
    timer.resume()
    self.timer = timer
    observe()
    queue.asyncAfter(deadline: .now() + settings.initialStateDelay) { [weak self] in
      self?.reportThermalStateIfChanged()
      self?.reportPowerStateIfChanged()
    }
  }

  private func observe() {
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                                        object: nil, queue: nil) { [weak self] _ in
        self?.queue.async { self?.reportThermalStateIfChanged() }
      })
    #if os(iOS) || os(visionOS) || os(macOS) || os(watchOS)
      observers.append(center.addObserver(forName: .NSProcessInfoPowerStateDidChange,
                                          object: nil, queue: nil) { [weak self] _ in
          self?.queue.async { self?.reportPowerStateIfChanged() }
        })
    #endif
    #if os(iOS) || os(visionOS)
      observers.append(center.addObserver(forName: UIDevice.batteryStateDidChangeNotification,
                                          object: nil, queue: nil) { [weak self] _ in
          self?.queue.async { self?.reportPowerStateIfChanged() }
        })
      observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                          object: nil, queue: nil) { [weak self] _ in
          self?.queue.async { self?.reportActivity() }
        })
      observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                          object: nil, queue: nil) { [weak self] _ in
          self?.queue.async { self?.resetWindow() }
        })
    #endif
  }

  // MARK: - device.activity

  private func resetWindow() {
    windowStart = Date()
    windowStartUptime = Device.monotonicTime
    cpuTicks = DeviceActivityReader.cpuTicks()
    processCPUTime = DeviceActivityReader.processCPUTime()
    taskEvents = DeviceActivityReader.taskEvents()
    threadCPUTimes = Dictionary(DeviceActivityReader.threads(mainThreadID: mainThreadID).map { ($0.id, $0.cpuTime) },
                                uniquingKeysWith: { $1 })
  }

  private func reportActivity() {
    let start = windowStart
    let period = Double(Device.monotonicTime &- windowStartUptime) / 1_000_000_000
    let previousTicks = cpuTicks
    let previousCPU = processCPUTime
    let previousEvents = taskEvents
    let previousThreads = threadCPUTimes
    let threads = DeviceActivityReader.threads(mainThreadID: mainThreadID)
    resetWindow()
    guard period > 0, period <= settings.longestWindow else {
      return
    }

    typealias Names = FederatedSemanticConventions.Device
    var attributes: [String: AttributeValue] = [
      Names.activityPeriod.rawValue: .double(period),
      Names.activityThreadCount.rawValue: .int(threads.count),
      Names.activityRunningThreadCount.rawValue: .int(threads.filter(\.isRunning).count),
    ]
    if let previousTicks, let ticks = cpuTicks, ticks.total > previousTicks.total {
      let busy = Double(ticks.busy &- previousTicks.busy) / Double(ticks.total - previousTicks.total)
      attributes[Names.activitySystemCpuUtilization.rawValue] = .double(min(max(busy, 0), 1))
    }
    if let previousCPU, let cpu = processCPUTime, cpu >= previousCPU {
      attributes[Names.activityProcessCpuTime.rawValue] = .double(Double(cpu - previousCPU) / 1_000_000_000)
    }
    if let previousEvents, let events = taskEvents {
      attributes[Names.activitySyscallCount.rawValue] = .int(Int(clamping: events.syscalls &- previousEvents.syscalls))
      attributes[Names.activityMachTrapCount.rawValue] = .int(Int(clamping: events.machTraps &- previousEvents.machTraps))
      attributes[Names.activityContextSwitchCount.rawValue] =
        .int(Int(clamping: events.contextSwitches &- previousEvents.contextSwitches))
      attributes[Names.activityFaultCount.rawValue] = .int(Int(clamping: events.faults &- previousEvents.faults))
    }
    if let ports = DeviceActivityReader.portCount() {
      attributes[Names.activityPortCount.rawValue] = .int(ports)
    }
    if let footprint = Device.processMemoryFootprint {
      attributes[FederatedSemanticConventions.Process.memoryUsage.rawValue] = .int(Int(clamping: footprint))
    }
    attributes[Names.activityThreads.rawValue] = .string(threadLines(threads, previous: previousThreads))
    if let thermalState {
      attributes[Names.thermalState.rawValue] = .string(Self.name(of: thermalState))
    }
    logger.logRecordBuilder()
      .setEventName(Self.activityEventName)
      .setTimestamp(start)
      .setAttributes(attributes)
      .emit()
  }

  /// The threads that used the most CPU over the window, one per line, `<id> <seconds> <name>`.
  /// A thread born during the window counts from zero; one that ended is missing.
  private func threadLines(_ threads: [DeviceActivityReader.ThreadSample], previous: [UInt64: UInt64]) -> String {
    var used: [(thread: DeviceActivityReader.ThreadSample, cpuTime: UInt64)] = []
    for thread in threads {
      let before = min(previous[thread.id] ?? 0, thread.cpuTime)
      if thread.cpuTime > before {
        used.append((thread, thread.cpuTime - before))
      }
    }
    used.sort { $0.cpuTime > $1.cpuTime }
    var lines: [String] = []
    for entry in used.prefix(settings.reportedThreads) {
      var line = String(format: "%llu %.3f", entry.thread.id, Double(entry.cpuTime) / 1_000_000_000)
      if !entry.thread.name.isEmpty {
        line += " " + entry.thread.name
      }
      lines.append(line)
    }
    return lines.joined(separator: "\n")
  }

  // MARK: - device.thermal and device.power

  private func reportThermalStateIfChanged() {
    let state = ProcessInfo.processInfo.thermalState
    guard state != thermalState else {
      return
    }
    thermalState = state
    logger.logRecordBuilder()
      .setEventName(Self.thermalEventName)
      .setTimestamp(Date())
      .setAttributes([FederatedSemanticConventions.Device.thermalState.rawValue: .string(Self.name(of: state))])
      .emit()
  }

  private func reportPowerStateIfChanged() {
    #if os(iOS) || os(visionOS)
      DispatchQueue.main.async {
        let device = UIDevice.current
        let batteryState = device.isBatteryMonitoringEnabled ? Self.name(of: device.batteryState) : nil
        let charge = device.isBatteryMonitoringEnabled && device.batteryLevel >= 0 ? Double(device.batteryLevel) : nil
        self.queue.async { self.reportPowerState(batteryState: batteryState, charge: charge) }
      }
    #else
      reportPowerState(batteryState: nil, charge: nil)
    #endif
  }

  private func reportPowerState(batteryState: String?, charge: Double?) {
    #if os(tvOS)
      let lowPowerMode = false
    #else
      let lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    #endif
    if let power, power.lowPowerMode == lowPowerMode, power.batteryState == batteryState {
      return
    }
    power = (lowPowerMode, batteryState)
    typealias Names = FederatedSemanticConventions.Device
    var attributes: [String: AttributeValue] = [Names.powerLowPowerMode.rawValue: .bool(lowPowerMode)]
    if let batteryState {
      attributes[Names.powerBatteryState.rawValue] = .string(batteryState)
    }
    if let charge {
      attributes[FederatedSemanticConventions.Hw.batteryCharge.rawValue] = .double((charge * 1000).rounded() / 1000)
    }
    logger.logRecordBuilder()
      .setEventName(Self.powerEventName)
      .setTimestamp(Date())
      .setAttributes(attributes)
      .emit()
  }

  static func name(of state: ProcessInfo.ThermalState) -> String {
    switch state {
    case .nominal: return "nominal"
    case .fair: return "fair"
    case .serious: return "serious"
    case .critical: return "critical"
    @unknown default: return "unknown"
    }
  }

  #if os(iOS) || os(visionOS)
    static func name(of state: UIDevice.BatteryState) -> String? {
      switch state {
      case .unplugged: return "unplugged"
      case .charging: return "charging"
      case .full: return "full"
      case .unknown: return nil
      @unknown default: return nil
      }
    }
  #endif
}
