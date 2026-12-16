/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Darwin
import Foundation
import MachO

/// Takes one stack sample of the main thread by walking its frame pointers.
///
/// A sample suspends the thread, reads its program counter and frame pointer, follows the chain
/// of frame records up its stack, and resumes it. Apple's arm64 ABI keeps a frame record in every
/// function that has a frame, so the chain is the call stack; a leaf function without a frame of
/// its own is the one caller it can miss. Every frame pointer is checked against the thread's
/// stack bounds before it is read, so a corrupt chain ends the walk rather than faulting.
///
/// Between the suspend and the resume this allocates nothing and takes no lock, as a hang's
/// stack trace capture doesn't: the main thread may hold the allocator's lock. It is an order of
/// magnitude cheaper than the KSCrash unwinder a hang uses, which consults each image's unwind
/// tables, and a profile takes a hundred samples a second where a hang takes one.
final class FramePointerSampler {
  private let buffer: UnsafeMutableBufferPointer<UInt>
  private var stackLow: UInt = 0
  private var stackHigh: UInt = 0

  init(maxFrames: Int) {
    buffer = UnsafeMutableBufferPointer<UInt>.allocate(capacity: max(maxFrames, 1))
    buffer.initialize(repeating: 0)
  }

  deinit {
    buffer.deallocate()
  }

  /// Reads the calling thread's stack bounds. Call on the main thread, before the first sample.
  func readStackBounds() {
    let thread = pthread_self()
    stackHigh = UInt(bitPattern: pthread_get_stackaddr_np(thread))
    let size = UInt(pthread_get_stacksize_np(thread))
    stackLow = stackHigh > size ? stackHigh - size : 0
  }

  /// Return addresses, innermost first, the program counter at index 0. `nil` when the thread
  /// couldn't be suspended or its registers read.
  /// Always `nil` on watchOS, which has no `thread_suspend` or `thread_get_state`.
  func sample(thread: thread_t) -> [UInt]? {
    #if os(watchOS)
      return nil
    #else
      guard stackHigh != 0, let base = buffer.baseAddress, thread_suspend(thread) == KERN_SUCCESS else {
        return nil
      }
      let count = walk(thread: thread, into: base, capacity: buffer.count)
      thread_resume(thread)
      guard count > 0 else {
        return nil
      }
      return Array(UnsafeBufferPointer(start: base, count: count))
    #endif
  }

  private func walk(thread: thread_t, into frames: UnsafeMutablePointer<UInt>, capacity: Int) -> Int {
    guard let registers = Self.registers(of: thread) else {
      return 0
    }
    frames[0] = Self.stripped(registers.pc)
    var count = 1
    var framePointer = registers.fp
    while count < capacity, framePointer % 8 == 0, framePointer >= stackLow,
          framePointer <= stackHigh - 2 * UInt(MemoryLayout<UInt>.size) {
      guard let record = UnsafePointer<UInt>(bitPattern: framePointer) else {
        break
      }
      let next = record[0]
      let returnAddress = Self.stripped(record[1])
      guard returnAddress != 0 else {
        break
      }
      frames[count] = returnAddress
      count += 1
      // The chain only ever moves toward the stack's base; anything else is a corrupt record.
      guard next > framePointer else {
        break
      }
      framePointer = next
    }
    return count
  }

  private static func registers(of thread: thread_t) -> (pc: UInt, fp: UInt)? {
    #if os(watchOS)
      return nil
    #elseif arch(arm64)
      var state = arm_thread_state64_t()
      var count = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
      let result = withUnsafeMutablePointer(to: &state) { pointer in
        pointer.withMemoryRebound(to: natural_t.self, capacity: Int(count)) {
          thread_get_state(thread, ARM_THREAD_STATE64, $0, &count)
        }
      }
      guard result == KERN_SUCCESS else {
        return nil
      }
      return (UInt(state.__pc), UInt(state.__fp))
    #elseif arch(x86_64)
      var state = x86_thread_state64_t()
      var count = mach_msg_type_number_t(MemoryLayout<x86_thread_state64_t>.size / MemoryLayout<natural_t>.size)
      let result = withUnsafeMutablePointer(to: &state) { pointer in
        pointer.withMemoryRebound(to: natural_t.self, capacity: Int(count)) {
          thread_get_state(thread, x86_THREAD_STATE64, $0, &count)
        }
      }
      guard result == KERN_SUCCESS else {
        return nil
      }
      return (UInt(state.__rip), UInt(state.__rbp))
    #else
      return nil
    #endif
  }

  /// Clears pointer authentication bits from a return address. User code on Apple's arm64
  /// platforms lives below 64 GB, which is the mask KSCrash applies for the same reason.
  private static func stripped(_ address: UInt) -> UInt {
    #if arch(arm64)
      return address & 0x0000_000F_FFFF_FFFF
    #else
      return address
    #endif
  }
}

/// Names the image each address falls in, with its UUID, so a backend can symbolicate a profile
/// from the app's dSYMs. Uses `dladdr`, which takes dyld's lock, so call it with every thread
/// running, never during a sample.
enum ImageResolver {
  static func resolve(_ addresses: [UInt]) -> (frames: [UInt: ProfileTree.Frame], images: [String]) {
    var frames: [UInt: ProfileTree.Frame] = [:]
    var imageIndex: [UInt: Int] = [:]
    var images: [String] = []
    for address in addresses {
      var info = Dl_info()
      guard dladdr(UnsafeRawPointer(bitPattern: address), &info) != 0, let header = info.dli_fbase else {
        continue
      }
      let base = UInt(bitPattern: header)
      let index = imageIndex[base] ?? images.count
      if index == images.count {
        imageIndex[base] = index
        let path = info.dli_fname.map { String(cString: $0) } ?? ""
        let name = path.split(separator: "/").last.map(String.init) ?? "???"
        images.append("\(name) \(uuid(header: header) ?? "???")")
      }
      frames[address] = ProfileTree.Frame(image: index, offset: address - base)
    }
    return (frames, images)
  }

  /// The image's `LC_UUID`, in the lowercase form of an Apple crash report's Binary Images.
  private static func uuid(header: UnsafeMutableRawPointer) -> String? {
    let machHeader = header.assumingMemoryBound(to: mach_header_64.self).pointee
    guard machHeader.magic == MH_MAGIC_64 else {
      return nil
    }
    var command = UnsafeRawPointer(header) + MemoryLayout<mach_header_64>.size
    for _ in 0 ..< machHeader.ncmds {
      let loadCommand = command.assumingMemoryBound(to: load_command.self).pointee
      if loadCommand.cmd == LC_UUID {
        let uuid = command.assumingMemoryBound(to: uuid_command.self).pointee.uuid
        return withUnsafeBytes(of: uuid) { $0.map { String(format: "%02x", $0) }.joined() }
      }
      command += Int(loadCommand.cmdsize)
    }
    return nil
  }
}
