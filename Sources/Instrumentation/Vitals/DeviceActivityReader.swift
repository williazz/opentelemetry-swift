/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@preconcurrency import Darwin
import Foundation

/// The system and process counters behind a `device.activity` event, from public Mach calls.
enum DeviceActivityReader {
  /// The CPU ticks every processor has spent in each state since boot.
  struct CPUTicks: Equatable {
    var busy: UInt64
    var total: UInt64
  }

  /// This task's counts since it started.
  struct TaskEvents: Equatable {
    var syscalls: UInt64
    var machTraps: UInt64
    var contextSwitches: UInt64
    var faults: UInt64
  }

  struct ThreadSample: Equatable {
    /// The system-wide thread identifier, as `pthread_threadid_np` and Instruments report it.
    let id: UInt64
    let name: String
    let cpuTime: UInt64
    let isRunning: Bool
  }

  nonisolated(unsafe) private static let host = mach_host_self()

  /// All processors' ticks in user, system and nice time, and in all states, from
  /// `host_statistics(HOST_CPU_LOAD_INFO)`.
  static func cpuTicks() -> CPUTicks? {
    var info = host_cpu_load_info()
    var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    guard result == KERN_SUCCESS else {
      return nil
    }
    let ticks = withUnsafeBytes(of: info.cpu_ticks) { Array($0.bindMemory(to: natural_t.self)) }
    let user = UInt64(ticks[Int(CPU_STATE_USER)])
    let system = UInt64(ticks[Int(CPU_STATE_SYSTEM)])
    let nice = UInt64(ticks[Int(CPU_STATE_NICE)])
    let idle = UInt64(ticks[Int(CPU_STATE_IDLE)])
    return CPUTicks(busy: user + system + nice, total: user + system + nice + idle)
  }

  /// BSD system calls, Mach traps, context switches and page faults, from
  /// `task_info(TASK_EVENTS_INFO)`.
  static func taskEvents() -> TaskEvents? {
    var info = task_events_info()
    var count = mach_msg_type_number_t(MemoryLayout<task_events_info>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_EVENTS_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else {
      return nil
    }
    return TaskEvents(syscalls: UInt64(info.syscalls_unix),
                      machTraps: UInt64(info.syscalls_mach),
                      contextSwitches: UInt64(info.csw),
                      faults: UInt64(info.faults))
  }

  /// Every thread of this task, with its CPU time so far and run state, from `task_threads` and
  /// `thread_info`.
  static func threads(mainThreadID: UInt64?) -> [ThreadSample] {
    var list: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else {
      return []
    }
    defer {
      for index in 0 ..< Int(count) {
        mach_port_deallocate(mach_task_self_, list[index])
      }
      vm_deallocate(mach_task_self_,
                    vm_address_t(UInt(bitPattern: list)),
                    vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
    }
    var samples: [ThreadSample] = []
    samples.reserveCapacity(Int(count))
    for index in 0 ..< Int(count) {
      let thread = list[index]
      guard let identifier = threadID(thread), let extended = extendedInfo(thread) else {
        continue
      }
      var name = withUnsafeBytes(of: extended.pth_name) { bytes in
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
      }
      if name.isEmpty, identifier == mainThreadID {
        name = "main"
      }
      samples.append(ThreadSample(id: identifier,
                                  name: name,
                                  cpuTime: extended.pth_user_time + extended.pth_system_time,
                                  isRunning: extended.pth_run_state == TH_STATE_RUNNING))
    }
    return samples
  }

  /// How many Mach port names this task holds, as Activity Monitor's Ports column counts them.
  static func portCount() -> Int? {
    var names: mach_port_name_array_t?
    var nameCount: mach_msg_type_number_t = 0
    var types: mach_port_type_array_t?
    var typeCount: mach_msg_type_number_t = 0
    guard mach_port_names(mach_task_self_, &names, &nameCount, &types, &typeCount) == KERN_SUCCESS else {
      return nil
    }
    if let names {
      vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: names)),
                    vm_size_t(Int(nameCount) * MemoryLayout<mach_port_name_t>.stride))
    }
    if let types {
      vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: types)),
                    vm_size_t(Int(typeCount) * MemoryLayout<mach_port_type_t>.stride))
    }
    return Int(nameCount)
  }

  /// The CPU time, user and system, of every thread this process has had, in nanoseconds.
  static func processCPUTime() -> UInt64? {
    Device.processCPUTime
  }

  private static func threadID(_ thread: thread_t) -> UInt64? {
    var info = thread_identifier_info()
    var count = mach_msg_type_number_t(MemoryLayout<thread_identifier_info>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        thread_info(thread, thread_flavor_t(THREAD_IDENTIFIER_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? info.thread_id : nil
  }

  private static func extendedInfo(_ thread: thread_t) -> thread_extended_info? {
    var info = thread_extended_info()
    var count = mach_msg_type_number_t(MemoryLayout<thread_extended_info>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        thread_info(thread, thread_flavor_t(THREAD_EXTENDED_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? info : nil
  }
}
