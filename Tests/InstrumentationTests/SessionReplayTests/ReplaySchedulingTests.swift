/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import SessionReplay
import XCTest

final class ReplaySchedulingTests: XCTestCase {
  private let config = SessionReplayConfig(minimumInterval: 0.25, maximumInterval: 2, mainThreadBudget: 0.02)

  func testWalksBackOffWhileNothingChanges() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    var now = 0.0
    var delays: [Double] = []
    for _ in 0 ..< 7 {
      scheduler.walked(at: now, duration: 0)
      _ = scheduler.found(changed: false, inWalkAt: now)
      let delay = scheduler.delay(from: now)
      delays.append(delay)
      now += delay
    }

    XCTAssertEqual(delays.map { ($0 * 1000).rounded() / 1000 }, [0.375, 0.563, 0.844, 1.266, 1.898, 2, 2])
  }

  func testAChangeReturnsToTheMinimumInterval() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0)
    _ = scheduler.found(changed: false, inWalkAt: 0)
    scheduler.walked(at: 1, duration: 0)
    _ = scheduler.found(changed: true, inWalkAt: 1)

    XCTAssertEqual(scheduler.delay(from: 1), 0.25)
  }

  func testTheNextWalkIsScheduledBeforeTheWalksResultArrives() {
    var scheduler = ReplayScheduler(config: config, now: 0)

    scheduler.walked(at: 0, duration: 0)
    XCTAssertEqual(scheduler.delay(from: 0), 0.25)

    XCTAssertTrue(scheduler.found(changed: false, inWalkAt: 0))
    XCTAssertEqual(scheduler.delay(from: 0), 0.375, accuracy: 1e-9)
  }

  func testAResultForAnEarlierWalkOnlySetsTheInterval() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0)
    scheduler.walked(at: 0.25, duration: 0)

    XCTAssertFalse(scheduler.found(changed: false, inWalkAt: 0))
    XCTAssertEqual(scheduler.delay(from: 0.25), 0.25)
    XCTAssertTrue(scheduler.found(changed: false, inWalkAt: 0.25))
    XCTAssertEqual(scheduler.delay(from: 0.25), 0.5625, accuracy: 1e-9)
  }

  func testOneSlowWalkSpendsSavedBudgetWithoutStretchingTheInterval() {
    var scheduler = ReplayScheduler(config: config, now: 0)

    scheduler.walked(at: 0, duration: 0.06)

    XCTAssertEqual(scheduler.delay(from: 0), 0.25)
  }

  func testWalksThatOutrunTheSavedBudgetStretchTheIntervalToFitIt() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0.06)
    scheduler.walked(at: 0.25, duration: 0.06)

    XCTAssertEqual(scheduler.delay(from: 0.25), 0.75, accuracy: 1e-9)
  }

  func testTheBudgetNeverHoldsAWalkBackPastTheMaximumInterval() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0.5)
    XCTAssertEqual(scheduler.delay(from: 0), 2, accuracy: 1e-9)

    scheduler.walked(at: 2, duration: 0)
    _ = scheduler.found(changed: true, inWalkAt: 2)
    XCTAssertEqual(scheduler.delay(from: 2), 0.25, accuracy: 1e-9)
  }

  func testDefaultWalksAreNeverMoreThanAFractionOfASecondApart() {
    var scheduler = ReplayScheduler(config: .default, now: 0)
    var now = 0.0
    var delays: [Double] = []
    for duration in [0, 0, 0, 0, 0, 0, 0.05, 0.05, 0.05] {
      scheduler.walked(at: now, duration: duration)
      _ = scheduler.found(changed: false, inWalkAt: now)
      delays.append(scheduler.delay(from: now))
      now += delays.last!
    }

    XCTAssertEqual(delays.max()!, 0.8, accuracy: 1e-9)
  }

  func testATouchBringsTheNextWalkForwardButNotPastTheBudget() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0)
    _ = scheduler.found(changed: false, inWalkAt: 0)
    scheduler.walked(at: 0.375, duration: 0)
    _ = scheduler.found(changed: false, inWalkAt: 0.375)
    scheduler.touched(at: 0.4)
    XCTAssertEqual(scheduler.delay(from: 0.4), 0.1, accuracy: 1e-9)

    scheduler.walked(at: 1, duration: 0.12)
    scheduler.touched(at: 1.05)
    XCTAssertEqual(scheduler.delay(from: 1.05), 0.95, accuracy: 1e-9)
  }

  func testAResultArrivingAfterATouchKeepsTheTouchesWalk() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0)
    scheduler.touched(at: 0.05)

    XCTAssertFalse(scheduler.found(changed: false, inWalkAt: 0))
    XCTAssertEqual(scheduler.delay(from: 0.05), 0.1, accuracy: 1e-9)
  }

  func testAChangeBringsTheNextWalkToTheMinimumIntervalAfterTheLastWalk() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0)
    _ = scheduler.found(changed: false, inWalkAt: 0)
    scheduler.walked(at: 0.375, duration: 0)
    _ = scheduler.found(changed: false, inWalkAt: 0.375)

    XCTAssertTrue(scheduler.changed(at: 0.4))
    XCTAssertEqual(scheduler.delay(from: 0.4), 0.225, accuracy: 1e-9)
    XCTAssertFalse(scheduler.changed(at: 0.45))

    scheduler.walked(at: 0.625, duration: 0)
    _ = scheduler.found(changed: false, inWalkAt: 0.625)
    XCTAssertTrue(scheduler.changed(at: 0.7))
    XCTAssertEqual(scheduler.delay(from: 0.7), 0.175, accuracy: 1e-9)
  }

  func testAChangeNeverBringsTheNextWalkPastTheBudget() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0.12)

    _ = scheduler.changed(at: 0.1)

    XCTAssertEqual(scheduler.delay(from: 0.1), 0.9, accuracy: 1e-9)
  }

  func testUnfinishedReadingBringsTheNextWalkForwardAndItsResultKeepsIt() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0.01)
    scheduler.readsPending(afterWalkAt: 0)

    XCTAssertEqual(scheduler.delay(from: 0.01), 0.04, accuracy: 1e-9)
    XCTAssertFalse(scheduler.found(changed: false, inWalkAt: 0))
    XCTAssertEqual(scheduler.delay(from: 0.01), 0.04, accuracy: 1e-9)
  }

  func testUnfinishedReadingNeverBringsTheNextWalkPastTheBudget() {
    var scheduler = ReplayScheduler(config: config, now: 0)
    scheduler.walked(at: 0, duration: 0.12)

    scheduler.readsPending(afterWalkAt: 0)

    XCTAssertEqual(scheduler.delay(from: 0), 1, accuracy: 1e-9)
  }

  func testSamplingIsDeterministicPerSessionAndMatchesTheRate() {
    let ids = (0 ..< 20000).map { "session-\($0)" }
    let sampled = ids.filter { ReplaySampler.isSampled(sessionId: $0, rate: 0.25) }

    XCTAssertEqual(Double(sampled.count) / Double(ids.count), 0.25, accuracy: 0.02)
    XCTAssertEqual(sampled, ids.filter { ReplaySampler.isSampled(sessionId: $0, rate: 0.25) })
    XCTAssertTrue(ReplaySampler.isSampled(sessionId: "x", rate: 1))
    XCTAssertFalse(ReplaySampler.isSampled(sessionId: "x", rate: 0))
  }
}
