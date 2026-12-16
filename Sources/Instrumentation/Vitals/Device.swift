/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@preconcurrency import Darwin
import Foundation
#if (os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)) && !targetEnvironment(macCatalyst)
  import os
#endif

/// The process and thread readings, from Darwin and Foundation.
enum Device {
  /// Nanoseconds on a clock that keeps counting while the device sleeps.
  static var monotonicTime: UInt64 {
    clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
  }

  /// CPU time, user and system, of every thread this process has had, in nanoseconds.
  static var processCPUTime: UInt64? {
    let time = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    return time == 0 ? nil : time
  }

  /// The CPUs available to this process.
  static var activeProcessorCount: Int {
    ProcessInfo.processInfo.activeProcessorCount
  }

  /// This process's physical footprint, in bytes.
  static var processMemoryFootprint: UInt64? {
    processVMInfo?.phys_footprint
  }

  /// This process's virtual memory counters, from `task_info(TASK_VM_INFO)`.
  static var processVMInfo: task_vm_info_data_t? {
    var info = task_vm_info_data_t()
    let words = MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
    var count = mach_msg_type_number_t(words)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: words) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? info : nil
  }

  /// Page faults this process has taken: minor ones, served without I/O, and major ones, which read a page in.
  static var processPageFaults: (minor: UInt64, major: UInt64)? {
    var usage = rusage()
    guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
    return (UInt64(clamping: usage.ru_minflt), UInt64(clamping: usage.ru_majflt))
  }

  /// Bytes and allocations live in this process's malloc zones.
  static var processHeap: (bytes: UInt64, blocks: UInt64)? {
    var statistics = malloc_statistics_t()
    malloc_zone_statistics(nil, &statistics)
    return (UInt64(statistics.size_in_use), UInt64(statistics.blocks_in_use))
  }

  /// What is left of this process's memory limit, in bytes: the limit minus the footprint. Nil on platforms
  /// without a limit, and where the system reports none, as the simulator does.
  static var processMemoryAvailable: UInt64? {
    #if (os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)) && !targetEnvironment(macCatalyst)
      let available = os_proc_available_memory()
      return available > 0 ? UInt64(available) : nil
    #else
      return nil
    #endif
  }

  /// The system-wide identifier of the calling thread, or nil if it can't be read.
  static var currentThreadID: UInt64? {
    var identifier: UInt64 = 0
    return pthread_threadid_np(nil, &identifier) == 0 ? identifier : nil
  }

  /// Whether the calling thread is the main one.
  static var isMainThread: Bool {
    pthread_main_np() == 1
  }
}
