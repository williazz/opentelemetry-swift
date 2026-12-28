/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import AppHang
import Foundation
import XCTest

/// A clock the test moves by hand, so every assertion about a duration is exact and no test
/// waits for real time to pass.
final class TestClock: @unchecked Sendable {
  private let start = Date(timeIntervalSince1970: 1_700_000_000)
  private let lock = NSLock()
  private var _seconds: TimeInterval = 0

  var seconds: TimeInterval { lock.withLock { _seconds } }

  func advance(_ interval: TimeInterval) {
    lock.withLock { _seconds += interval }
  }

  var clock: HangClock {
    HangClock(now: { [self] in start.addingTimeInterval(seconds) },
              uptime: { [self] in seconds })
  }

  func date(at offset: TimeInterval) -> Date {
    start.addingTimeInterval(offset)
  }
}

final class HangDetectorTests: XCTestCase {
  private var clock: TestClock!
  private var configuration: AppHangInstrumentationConfiguration!

  override func setUp() {
    super.setUp()
    clock = TestClock()
    configuration = AppHangInstrumentationConfiguration()
  }

  private func makeDetector() -> HangDetector {
    HangDetector(configuration: configuration, clock: clock.clock)
  }

  // MARK: - Detecting a hang

  func testWorkShorterThanTheThresholdIsNoHang() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.249)
    XCTAssertNil(detector.willSleep())
  }

  func testWorkAtTheThresholdIsAHang() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.25)

    let hang = detector.willSleep()

    XCTAssertEqual(hang?.start, clock.date(at: 0))
    XCTAssertEqual(hang?.duration ?? 0, 0.25, accuracy: 0.000_001)
    XCTAssertNil(hang?.stackTrace)
  }

  func testHangStartsWhenTheRunLoopWokeNotWhenItSlept() {
    let detector = makeDetector()
    clock.advance(5)
    detector.didWake()
    clock.advance(2)

    let hang = detector.willSleep()

    XCTAssertEqual(hang?.start, clock.date(at: 5))
    XCTAssertEqual(hang?.duration ?? 0, 2, accuracy: 0.000_001)
  }

  func testSleepingWithoutWakingIsNoHang() {
    let detector = makeDetector()
    clock.advance(10)
    XCTAssertNil(detector.willSleep())
  }

  func testEachRunLoopPassIsTimedOnItsOwn() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(1)
    XCTAssertNotNil(detector.willSleep())

    detector.didWake()
    clock.advance(0.1)
    XCTAssertNil(detector.willSleep(), "the idle time between passes is not part of the next one")
  }

  func testThresholdIsConfigurable() {
    configuration.hangThreshold = 2
    let detector = makeDetector()
    detector.didWake()
    clock.advance(1.9)
    XCTAssertNil(detector.willSleep())

    detector.didWake()
    clock.advance(2.1)
    XCTAssertNotNil(detector.willSleep())
  }

  // MARK: - Capturing the stack trace

  func testNoStackTraceIsDueWhileTheMainThreadIsIdle() {
    let detector = makeDetector()
    XCTAssertNil(detector.stackTraceIsDue())
  }

  func testNoStackTraceIsDueBelowTheStackTraceThreshold() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.16) // just under two thirds of 0.25
    XCTAssertNil(detector.stackTraceIsDue())
  }

  func testStackTraceIsDueOnceTheHangIsLikely() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.17)

    let ongoing = detector.stackTraceIsDue()

    XCTAssertEqual(ongoing?.startUptime, 0)
  }

  func testStackTraceThresholdIsConfigurable() {
    configuration.hangThreshold = 1
    configuration.stackTraceThreshold = 0.5
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.4)
    XCTAssertNil(detector.stackTraceIsDue())
    clock.advance(0.2)
    XCTAssertNotNil(detector.stackTraceIsDue())
  }

  func testOnlyOneCaptureRunsAtATime() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.2)

    XCTAssertNotNil(detector.stackTraceIsDue())
    XCTAssertNil(detector.stackTraceIsDue(), "a capture is already walking the stack")
  }

  func testCapturedStackTraceIsReportedWithTheHang() throws {
    let detector = makeDetector()
    let capture = CapturedStackTrace(addresses: [0x1000, 0x2000], isTruncated: false)
    detector.didWake()
    clock.advance(0.2)

    let ongoing = try XCTUnwrap(detector.stackTraceIsDue())
    detector.record(stackTrace: capture, for: ongoing)
    clock.advance(0.3)

    XCTAssertEqual(detector.willSleep()?.stackTrace, capture)
  }

  func testStackTraceIsTakenOncePerHang() throws {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.2)
    let ongoing = try XCTUnwrap(detector.stackTraceIsDue())
    detector.record(stackTrace: CapturedStackTrace(addresses: [0x1000], isTruncated: false), for: ongoing)

    clock.advance(1)

    XCTAssertNil(detector.stackTraceIsDue(), "the trace from the start of the hang is the useful one")
  }

  func testAFailedCaptureIsRetried() throws {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.2)
    let ongoing = try XCTUnwrap(detector.stackTraceIsDue())
    detector.record(stackTrace: nil, for: ongoing)

    XCTAssertNotNil(detector.stackTraceIsDue(), "no trace was taken, so the next poll tries again")
  }

  func testStackTraceFromAFinishedHangIsDropped() throws {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.2)
    let ongoing = try XCTUnwrap(detector.stackTraceIsDue())
    _ = detector.willSleep()

    detector.didWake()
    clock.advance(0.3)
    detector.record(stackTrace: CapturedStackTrace(addresses: [0x1000], isTruncated: false), for: ongoing)

    XCTAssertNil(detector.willSleep()?.stackTrace, "the trace belongs to work that has finished")
  }

  // MARK: - ANR

  func testNoANRIsDueBelowTheANRThreshold() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(4.999)
    XCTAssertNil(detector.anrIsDue())
  }

  func testANRIsDueOnceWithTheHangsStartAndStackTrace() throws {
    let detector = makeDetector()
    let stackTrace = CapturedStackTrace(addresses: [0x1000], isTruncated: false)
    clock.advance(1)
    detector.didWake()
    clock.advance(1)
    let ongoing = try XCTUnwrap(detector.stackTraceIsDue())
    detector.record(stackTrace: stackTrace, for: ongoing)
    clock.advance(4)

    let anr = try XCTUnwrap(detector.anrIsDue())

    XCTAssertEqual(anr.start, clock.date(at: 1))
    XCTAssertEqual(anr.startUptime, 1)
    XCTAssertEqual(anr.duration, 5, accuracy: 0.000_001)
    XCTAssertEqual(anr.stackTrace, stackTrace)
    clock.advance(10)
    XCTAssertNil(detector.anrIsDue(), "a hang is reported as an ANR once")
  }

  func testHangReportedAsAnANRIsNotRecordedAgainWhenItEnds() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(5)
    XCTAssertNotNil(detector.anrIsDue())
    clock.advance(1)

    XCTAssertNil(detector.willSleep())
  }

  func testHangThatEndsBeforeTheANRThresholdIsAHang() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(4)
    XCTAssertNil(detector.anrIsDue())

    XCTAssertNotNil(detector.willSleep())
  }

  func testNoANRIsDueWhenANRsAreOff() {
    configuration.anrThreshold = nil
    let detector = makeDetector()
    detector.didWake()
    clock.advance(60)

    XCTAssertNil(detector.anrIsDue())
    XCTAssertNotNil(detector.willSleep())
  }

  func testMainThreadIsBusyUntilTheRunLoopPassEnds() throws {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(5)
    let anr = try XCTUnwrap(detector.anrIsDue())
    XCTAssertTrue(detector.isBusy(since: anr.startUptime))

    _ = detector.willSleep()
    XCTAssertFalse(detector.isBusy(since: anr.startUptime))
    detector.didWake()
    XCTAssertFalse(detector.isBusy(since: anr.startUptime), "a later pass is not the hang")
  }

  // MARK: - Background

  func testHangInProgressIsDroppedWhenTheAppLeavesTheForeground() {
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.1)
    detector.enteredBackground()
    clock.advance(3600) // suspended, which stops the main thread without hanging it

    XCTAssertNil(detector.willSleep())
  }

  func testNothingIsRecordedWhileTheAppIsInTheBackground() {
    let detector = makeDetector()
    detector.enteredBackground()
    detector.didWake()
    clock.advance(10)

    XCTAssertNil(detector.willSleep())
    XCTAssertNil(detector.stackTraceIsDue())
  }

  func testTheRunLoopPassThatReturnsToTheForegroundIsNoHang() {
    let detector = makeDetector()
    detector.enteredBackground()
    detector.didWake()
    clock.advance(3600)
    detector.enteringForeground()

    XCTAssertNil(detector.willSleep())
  }

  func testHangsAreRecordedAgainAfterReturningToTheForeground() {
    let detector = makeDetector()
    detector.enteredBackground()
    detector.enteringForeground()
    detector.didWake()
    clock.advance(0.5)

    XCTAssertNotNil(detector.willSleep())
  }

  func testADetectorStartedInTheBackgroundRecordsNothing() {
    let detector = HangDetector(configuration: configuration, clock: clock.clock, isForeground: false)
    detector.didWake()
    clock.advance(1)

    XCTAssertNil(detector.willSleep())
  }

  // MARK: - Jitter

  /// Runs `count` passes of the run loop, each busy for `busy` and starting `every` after the
  /// last, and collects the jitter the watchdog would find after each one.
  private func runPasses(_ detector: HangDetector, count: Int, busy: TimeInterval,
                         every: TimeInterval = 0.1) -> [HangDetector.Jitter] {
    var jitters: [HangDetector.Jitter] = []
    for _ in 0 ..< count {
      detector.didWake()
      clock.advance(busy)
      XCTAssertNil(detector.willSleep())
      clock.advance(every - busy)
      jitters += [detector.jitterIsDue()].compactMap { $0 }
    }
    return jitters
  }

  private func turnJitterOn(busyRate: Double = 0.5) {
    configuration.jitterBusyRate = busyRate
    configuration.jitterPeriod = 1
  }

  func testShortPassesThatReachTheBusyRateAreJitter() throws {
    turnJitterOn()
    let detector = makeDetector()

    let jitters = runPasses(detector, count: 9, busy: 0.06)

    let jitter = try XCTUnwrap(jitters.first)
    XCTAssertEqual(jitters.count, 1)
    XCTAssertEqual(jitter.passCount, 9)
    XCTAssertEqual(jitter.busyTime, 0.54, accuracy: 0.000_001)
    XCTAssertEqual(jitter.end.timeIntervalSince(clock.date(at: 0)), 0.86, accuracy: 0.000_001)
    XCTAssertEqual(jitter.busyRate, 0.5)
    XCTAssertEqual(jitter.period, 1)
  }

  func testShortPassesBelowTheBusyRateAreNoJitter() {
    turnJitterOn()
    let detector = makeDetector()

    XCTAssertEqual(runPasses(detector, count: 30, busy: 0.04).count, 0)
  }

  func testSustainedLoadReportsOncePerPeriod() {
    turnJitterOn()
    let detector = makeDetector()

    XCTAssertEqual(runPasses(detector, count: 30, busy: 0.06).count, 3)
  }

  func testJitterIsReportedOnce() {
    turnJitterOn()
    let detector = makeDetector()
    _ = runPasses(detector, count: 9, busy: 0.06)

    XCTAssertNil(detector.jitterIsDue())
  }

  func testAHangIsNotJitter() {
    turnJitterOn(busyRate: 0.25)
    let detector = makeDetector()
    detector.didWake()
    clock.advance(0.3)

    XCTAssertNotNil(detector.willSleep())
    XCTAssertNil(detector.jitterIsDue())
  }

  func testJitterIsOffUnlessConfigured() {
    let detector = makeDetector()

    XCTAssertEqual(runPasses(detector, count: 30, busy: 0.2).count, 0)
  }

  func testBusyTimeOlderThanThePeriodIsForgotten() {
    turnJitterOn()
    let detector = makeDetector()
    _ = runPasses(detector, count: 5, busy: 0.06)
    clock.advance(2)

    XCTAssertEqual(runPasses(detector, count: 5, busy: 0.06).count, 0)
  }

  func testLeavingTheForegroundForgetsBusyTime() {
    turnJitterOn()
    let detector = makeDetector()
    _ = runPasses(detector, count: 5, busy: 0.06)
    detector.enteredBackground()
    detector.enteringForeground()

    XCTAssertEqual(runPasses(detector, count: 5, busy: 0.06).count, 0)
  }

  // MARK: - Hitches

  /// Reports `count` late frames, each `hitch` late and `every` after the last, and collects the
  /// jitter the watchdog would find after each one.
  private func runHitches(_ detector: HangDetector, count: Int, hitch: TimeInterval,
                          every: TimeInterval = 0.25) -> [HangDetector.Jitter] {
    var jitters: [HangDetector.Jitter] = []
    for _ in 0 ..< count {
      clock.advance(every)
      detector.recordHitch(duration: hitch)
      jitters += [detector.jitterIsDue()].compactMap { $0 }
    }
    return jitters
  }

  private func countHitches(ratio: Double) {
    configuration.jitterHitchTimeRatio = ratio
    configuration.jitterPeriod = 1
  }

  func testLateFramesThatReachTheHitchTimeRatioAreJitter() throws {
    countHitches(ratio: 0.05)
    let detector = makeDetector()

    let jitters = runHitches(detector, count: 2, hitch: 0.03125)

    let jitter = try XCTUnwrap(jitters.first)
    XCTAssertEqual(jitters.count, 1)
    XCTAssertEqual(jitter.hitchCount, 2)
    XCTAssertEqual(jitter.hitchTime, 0.0625, accuracy: 0.000_001)
    XCTAssertEqual(jitter.end, clock.date(at: 0.5))
    XCTAssertEqual(jitter.hitchTimeRatio, 0.05)
    XCTAssertNil(jitter.busyRate)
  }

  func testLateFramesBelowTheHitchTimeRatioAreNoJitter() {
    countHitches(ratio: 0.1)
    let detector = makeDetector()

    XCTAssertEqual(runHitches(detector, count: 12, hitch: 0.0078125).count, 0)
  }

  func testSustainedHitchesReportAtMostOncePerPeriod() {
    countHitches(ratio: 0.01)
    let detector = makeDetector()

    XCTAssertEqual(runHitches(detector, count: 12, hitch: 0.03125).count, 3)
  }

  func testALateFrameAsLongAsAHangIsNotJitter() {
    countHitches(ratio: 0.01)
    let detector = makeDetector()

    XCTAssertEqual(runHitches(detector, count: 4, hitch: 0.25).count, 0)
  }

  func testLateFramesAreNotCountedUnlessConfigured() {
    turnJitterOn()
    let detector = makeDetector()

    XCTAssertEqual(runHitches(detector, count: 12, hitch: 0.2).count, 0)
  }

  func testLateFramesInTheBackgroundAreNotJitter() {
    countHitches(ratio: 0.01)
    let detector = makeDetector()
    detector.enteredBackground()

    XCTAssertEqual(runHitches(detector, count: 12, hitch: 0.03125).count, 0)
  }

  func testBusyJitterCarriesTheHitchesInItsWindow() throws {
    turnJitterOn()
    configuration.jitterHitchTimeRatio = 1
    let detector = makeDetector()
    _ = runHitches(detector, count: 1, hitch: 0.03125, every: 0.05)

    let jitter = try XCTUnwrap(runPasses(detector, count: 9, busy: 0.06).first)

    XCTAssertEqual(jitter.hitchCount, 1)
    XCTAssertEqual(jitter.hitchTime, 0.03125, accuracy: 0.000_001)
    XCTAssertEqual(jitter.passCount, 9)
  }

  func testPassesInTheBackgroundAreNotJitter() {
    turnJitterOn()
    let detector = makeDetector()
    detector.enteredBackground()

    XCTAssertEqual(runPasses(detector, count: 30, busy: 0.09).count, 0)
  }
}
