/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if CrashReporting

import XCTest
@testable import Crash

/// Reports here follow the layout of KSCrash's Apple-format filter, trimmed from a real
/// `fatalError` report of the demo app in the iOS simulator.
final class AppleReportFittingTests: XCTestCase {
  private static let header = """
  Incident Identifier: EF4370D0-64EF-40F0-96CD-EF2F72C928F3
  Process:             HackerNewsDemo [5867]
  Code Type:           ARM-64 (Native)

  Exception Type:  EXC_BREAKPOINT (SIGTRAP)
  Exception Codes: KERN_INVALID_ADDRESS at 0x00000001c16c415c
  Triggered by Thread:  1
  """

  private static let appImage = "0x10251c000 - 0x102b3bfff HackerNewsDemo arm64  <84cddc91c9cc34239b585be3eefb7f46> /Containers/Bundle/Application/X/HackerNewsDemo.app/HackerNewsDemo"
  private static let kernelImage = "0x104178000 - 0x1041b3fff libsystem_kernel.dylib arm64  <26cfe427c18031458d46de3129b1cd2a> /usr/lib/system/libsystem_kernel.dylib"
  private static let swiftCoreImage = "0x1c15c8000 - 0x1c1a2ffff libswiftCore.dylib arm64  <0a5e1fc2a26d3f3b8a37a0e1e7c7e0f1> /usr/lib/swift/libswiftCore.dylib"
  private static let objcImage = "0x1c0001000 - 0x1c003ffff libobjc.A.dylib arm64  <11111111111111111111111111111111> /usr/lib/libobjc.A.dylib"

  /// Images no frame points into, padded to the length of real simulator paths.
  private static func unusedImages(_ count: Int) -> [String] {
    (0 ..< count).map { index in
      let start = 0x2_0000_0000 + UInt64(index) * 0x10_0000
      return String(format: "0x%llx - 0x%llx Unused%d arm64  <%032d> /Library/Developer/CoreSimulator/Volumes/iOS_24A434/RuntimeRoot/System/Library/PrivateFrameworks/Unused%d.framework/Unused%d",
                    start, start + 0xFFFF, index, index, index, index)
    }
  }

  private static func idleThread(_ index: Int) -> String {
    """

    Thread \(index):
    0   libsystem_kernel.dylib        \t0x000000010417a698 0x104178000 + 9880
    """
  }

  /// A stack overflow's crashed thread: `count` frames of one recursive app function.
  private static func recursiveFrames(_ count: Int) -> [String] {
    (2 ..< count + 2).map { "\($0)   HackerNewsDemo                \t0x0000000102521bd0 0x10251c000 + 23504" }
  }

  private static func report(threads: Int = 3, lastException: Bool = false, symbolicated: Bool = false, recursion: Int = 0, unused: Int = 400) -> String {
    let callerFrame = symbolicated
      ? "1   HackerNewsDemo                \t0x0000000102521bbc CrashType.trigger() + 92"
      : "1   HackerNewsDemo                \t0x0000000102521bbc 0x10251c000 + 23484"
    var text = header + "\n" + idleThread(0) + "\n"
    text += """

    Thread 1 name:  Dispatch queue: com.apple.main-thread
    Thread 1 Crashed:
    0   libswiftCore.dylib            \t0x00000001c16c415c 0x1c15c8000 + 1032540
    \(([callerFrame] + recursiveFrames(recursion)).joined(separator: "\n"))

    """
    for index in 2 ..< max(threads, 2) {
      text += idleThread(index) + "\n"
    }
    if lastException {
      text += """

      Last Exception Backtrace:
      0   libobjc.A.dylib               \t0x00000001c0005000 0x1c0001000 + 16384

      """
    }
    text += """

    Thread 1 crashed with ARM-64 Thread State:
        pc: 0x00000001c16c415c     fp: 0x000000016f792c10     sp: 0x000000016f792bf0     lr: 0x00000001c16c415c

    Binary Images:
    \(([appImage, kernelImage, objcImage, swiftCoreImage] + unusedImages(unused)).joined(separator: "\n"))

    Extra Information:
    Stack Dump (0x000000016f792ba0-0x000000016f792c90):
    """
    return text
  }

  func testReportWithinTheLimitIsUnchanged() {
    let report = Self.report(unused: 2)
    XCTAssertEqual(AppleReportFitting.fit(report, maxBytes: report.utf8.count), report)
  }

  func testImagesAreCutToThoseTheStacksPointInto() {
    let fitted = AppleReportFitting.fit(Self.report(), maxBytes: 4 * 1024)

    XCTAssertLessThanOrEqual(fitted.utf8.count, 4 * 1024)
    XCTAssertTrue(fitted.hasSuffix("Binary Images:\n\(Self.appImage)\n\(Self.kernelImage)\n\(Self.swiftCoreImage)\n"), fitted)
    XCTAssertFalse(fitted.contains("Unused"))
    XCTAssertFalse(fitted.contains("Extra Information:"))
    for thread in ["Thread 0:", "Thread 1 Crashed:", "Thread 2:", "Thread 1 crashed with ARM-64 Thread State:"] {
      XCTAssertTrue(fitted.contains(thread), thread)
    }
  }

  func testThreadsThatDidNotCrashAreDroppedFromTheLastUntilItFits() {
    let report = Self.report(threads: 40)
    let allThreads = AppleReportFitting.fit(report, maxBytes: report.utf8.count - 1)
    XCTAssertTrue(allThreads.contains("Thread 39:"))

    let fitted = AppleReportFitting.fit(report, maxBytes: allThreads.utf8.count - 200)

    XCTAssertLessThanOrEqual(fitted.utf8.count, allThreads.utf8.count - 200)
    XCTAssertTrue(fitted.contains("Thread 0:"))
    XCTAssertTrue(fitted.contains("Thread 1 name:  Dispatch queue: com.apple.main-thread\nThread 1 Crashed:"))
    XCTAssertTrue(fitted.contains("Thread 30:"))
    XCTAssertFalse(fitted.contains("Thread 39:"))
    XCTAssertFalse(fitted.contains("\n\n\n"), "a dropped thread left its blank line behind")
    XCTAssertTrue(fitted.contains(Self.swiftCoreImage))
    XCTAssertTrue(fitted.contains(Self.appImage))
  }

  func testCrashedThreadAndItsImagesSurviveAnyThreadCount() {
    let fitted = AppleReportFitting.fit(Self.report(threads: 400), maxBytes: 2 * 1024)

    XCTAssertTrue(fitted.contains("Thread 1 Crashed:\n0   libswiftCore.dylib"))
    XCTAssertTrue(fitted.hasSuffix("\(Self.swiftCoreImage)\n"), fitted)
    XCTAssertTrue(fitted.contains(Self.appImage))
  }

  func testCrashedThreadTooLongForTheLimitKeepsItsEndsAndImages() {
    let report = Self.report(recursion: 1000)
    XCTAssertTrue(report.contains("\n1001   HackerNewsDemo"))

    let fitted = AppleReportFitting.fit(report, maxBytes: 4 * 1024)

    XCTAssertLessThanOrEqual(fitted.utf8.count, 4 * 1024)
    XCTAssertTrue(fitted.contains("Thread 1 Crashed:\n0   libswiftCore.dylib"))
    XCTAssertTrue(fitted.contains("\n1   HackerNewsDemo"))
    XCTAssertTrue(fitted.contains("\n1001   HackerNewsDemo"))
    XCTAssertFalse(fitted.contains("\n500   HackerNewsDemo"))
    XCTAssertTrue(fitted.contains("Thread 1 crashed with ARM-64 Thread State:"))
    XCTAssertTrue(fitted.hasSuffix("\(Self.swiftCoreImage)\n"), fitted)
    XCTAssertTrue(fitted.contains(Self.appImage))
  }

  func testLastExceptionBacktraceKeepsItsImages() {
    let fitted = AppleReportFitting.fit(Self.report(lastException: true), maxBytes: 4 * 1024)

    XCTAssertTrue(fitted.contains("Last Exception Backtrace:\n0   libobjc.A.dylib"))
    XCTAssertTrue(fitted.contains(Self.objcImage))
  }

  func testSymbolicatedFramesAreMatchedByAddress() {
    let fitted = AppleReportFitting.fit(Self.report(symbolicated: true), maxBytes: 4 * 1024)

    XCTAssertTrue(fitted.contains("CrashType.trigger() + 92"))
    XCTAssertTrue(fitted.contains(Self.appImage))
  }

  func testReportWithoutAnImageListIsCutFromTheEnd() {
    let report = Self.header + String(repeating: "\n0   libsystem_kernel.dylib", count: 200)
    XCTAssertEqual(AppleReportFitting.fit(report, maxBytes: 300), UTF8Truncation.truncate(report, maxBytes: 300))
  }
}

#endif
