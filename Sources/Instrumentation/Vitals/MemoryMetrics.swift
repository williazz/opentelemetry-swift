/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// Reports the process's memory as asynchronous metrics through the global `MeterProvider`: the footprint, the
/// virtual, resident and compressed sizes, page faults, and the malloc heap.
///
/// The instruments are registered once, at the first span, record or manager creation after the app registers a
/// `MeterProvider` other than the default no-op one. Nothing is read until a metric reader collects, and every
/// instrument of one collection shares one reading.
package final class MemoryMetrics: @unchecked Sendable {
  static let instrumentationScope = "io.opentelemetry.vitals"

  private static let lock = NSLock()
  nonisolated(unsafe) private static var registered = false
  nonisolated(unsafe) private static var shared: MemoryMetrics?

  /// Registers the instruments with the global `MeterProvider`, once, if the app has registered one.
  package static func registerIfReady() {
    guard !lock.withLock({ registered }) else { return }
    let provider = OpenTelemetry.instance.meterProvider
    guard !(provider is DefaultMeterProvider) else { return }
    let metrics: MemoryMetrics? = lock.withLock {
      guard !registered else { return nil }
      registered = true
      let metrics = MemoryMetrics(reader: SystemMemoryReader())
      shared = metrics
      return metrics
    }
    metrics?.register(on: provider)
  }

  /// Readings taken within this long of each other count as one collection's.
  private static let snapshotLifetime: UInt64 = 100_000_000

  private let reader: MemoryReader
  private let snapshotLock = NSLock()
  private var snapshot: (time: UInt64, value: MemorySnapshot)?

  init(reader: MemoryReader) {
    self.reader = reader
  }

  func currentSnapshot() -> MemorySnapshot {
    snapshotLock.withLock {
      let now = reader.now()
      if let snapshot, now - snapshot.time < Self.snapshotLifetime {
        return snapshot.value
      }
      let value = reader.snapshot()
      snapshot = (now, value)
      return value
    }
  }

  func register(on provider: some MeterProvider) {
    let meter = provider.meterBuilder(name: Self.instrumentationScope).build()
    register(on: meter)
  }

  private func register(on meter: some Meter) {
    let faultType = SemanticConventions.System.pagingFaultType.rawValue

    _ = meter.upDownCounterBuilder(name: "process.memory.usage")
      .setUnit("By")
      .setDescription("The process's physical footprint: dirty and compressed memory.")
      .buildWithCallback { [self] measurement in
        if let value = currentSnapshot().footprint { measurement.record(value: Int(clamping: value)) }
      }
    _ = meter.upDownCounterBuilder(name: "process.memory.virtual")
      .setUnit("By")
      .setDescription("The process's virtual address space in use.")
      .buildWithCallback { [self] measurement in
        if let value = currentSnapshot().virtual { measurement.record(value: Int(clamping: value)) }
      }
    _ = meter.upDownCounterBuilder(name: "process.memory.resident")
      .setUnit("By")
      .setDescription("The process's memory resident in RAM, clean and dirty.")
      .buildWithCallback { [self] measurement in
        if let value = currentSnapshot().resident { measurement.record(value: Int(clamping: value)) }
      }
    _ = meter.upDownCounterBuilder(name: "process.memory.compressed")
      .setUnit("By")
      .setDescription("The process's memory held by the compressor.")
      .buildWithCallback { [self] measurement in
        if let value = currentSnapshot().compressed { measurement.record(value: Int(clamping: value)) }
      }
    _ = meter.counterBuilder(name: "process.paging.faults")
      .setUnit("{fault}")
      .setDescription("Page faults the process has taken.")
      .buildWithCallback { [self] measurement in
        guard let faults = currentSnapshot().faults else { return }
        measurement.record(value: Int(clamping: faults.minor), attributes: [faultType: .string("minor")])
        measurement.record(value: Int(clamping: faults.major), attributes: [faultType: .string("major")])
      }
    _ = meter.upDownCounterBuilder(name: "process.memory.heap.usage")
      .setUnit("By")
      .setDescription("Bytes the process's malloc zones hold in live allocations.")
      .buildWithCallback { [self] measurement in
        if let heap = currentSnapshot().heap { measurement.record(value: Int(clamping: heap.bytes)) }
      }
    _ = meter.upDownCounterBuilder(name: "process.memory.heap.allocations")
      .setUnit("{allocation}")
      .setDescription("Live allocations in the process's malloc zones.")
      .buildWithCallback { [self] measurement in
        if let heap = currentSnapshot().heap { measurement.record(value: Int(clamping: heap.blocks)) }
      }
  }
}

/// One reading of the process's memory. A field the system didn't report is nil.
struct MemorySnapshot {
  var footprint: UInt64?
  var virtual: UInt64?
  var resident: UInt64?
  var compressed: UInt64?
  var faults: (minor: UInt64, major: UInt64)?
  var heap: (bytes: UInt64, blocks: UInt64)?
}

protocol MemoryReader: Sendable {
  func now() -> UInt64
  func snapshot() -> MemorySnapshot
}

struct SystemMemoryReader: MemoryReader {
  func now() -> UInt64 {
    Device.monotonicTime
  }

  func snapshot() -> MemorySnapshot {
    let vm = Device.processVMInfo
    return MemorySnapshot(footprint: vm?.phys_footprint,
                          virtual: vm?.virtual_size,
                          resident: vm?.resident_size,
                          compressed: vm?.compressed,
                          faults: Device.processPageFaults,
                          heap: Device.processHeap)
  }
}
