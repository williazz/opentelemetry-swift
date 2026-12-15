/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// When to walk the view tree next. Walks run at `minimumInterval` while the screen changes,
/// back off towards `maximumInterval` while it does not, come early after a touch, and stretch
/// once their main-thread time outruns the budget. The budget is a bucket: it fills at
/// `mainThreadBudget` seconds per second up to `burst`, and each walk drains its duration, so one
/// slow walk spends saved time instead of stopping replay. Its debt is capped at one
/// `maximumInterval` of budget, so the budget never holds a walk back past `maximumInterval`.
struct ReplayScheduler {
  let minimumInterval: TimeInterval
  let maximumInterval: TimeInterval
  let mainThreadBudget: Double
  static let backoff = 1.5
  static let touchDelay: TimeInterval = 0.1
  static let readFollowUp: TimeInterval = 0.05
  static let burst: TimeInterval = 0.1

  private(set) var interval: TimeInterval
  private(set) var nextWalk: TimeInterval
  private var earliestWalk: TimeInterval
  private var lastWalk: TimeInterval
  private var credit: TimeInterval
  private var creditTime: TimeInterval
  private var pulledForward = false

  init(config: SessionReplayConfig, now: TimeInterval) {
    minimumInterval = config.minimumInterval
    maximumInterval = config.maximumInterval
    mainThreadBudget = config.mainThreadBudget
    interval = config.minimumInterval
    nextWalk = now
    earliestWalk = now
    lastWalk = -.infinity
    credit = Self.burst
    creditTime = now
  }

  /// Records a walk that started at `start` and took `duration` seconds of main-thread time, and
  /// schedules the next one at the current interval. Call it on the main thread as the walk ends,
  /// before its result is known, so a slow capture queue never holds back the next walk.
  mutating func walked(at start: TimeInterval, duration: TimeInterval) {
    credit = max(-maximumInterval * mainThreadBudget, min(Self.burst, credit + (start - creditTime) * mainThreadBudget) - duration)
    creditTime = start
    lastWalk = start
    pulledForward = false
    earliestWalk = start + max(0, -credit) / mainThreadBudget
    nextWalk = max(start + interval, earliestWalk)
  }

  /// Records whether the walk that started at `start` found a change: a change returns to
  /// `minimumInterval`, no change backs off. Moves the next walk when that walk is still the
  /// latest and no touch or change has moved it since. Returns whether the next walk moved.
  mutating func found(changed: Bool, inWalkAt start: TimeInterval) -> Bool {
    interval = changed ? minimumInterval : min(maximumInterval, interval * Self.backoff)
    guard start == lastWalk, !pulledForward else { return false }
    let target = max(lastWalk + interval, earliestWalk)
    guard target != nextWalk else { return false }
    nextWalk = target
    return true
  }

  /// Brings the next walk forward to `readFollowUp` after the walk that started at `start`, because
  /// it left reading unfinished, never earlier than the budget allows. Call it after `walked`.
  mutating func readsPending(afterWalkAt start: TimeInterval) {
    let target = max(earliestWalk, start + Self.readFollowUp)
    guard target < nextWalk else { return }
    nextWalk = target
    pulledForward = true
  }

  /// Brings the next walk forward after a touch, never earlier than the budget allows.
  mutating func touched(at now: TimeInterval) {
    interval = minimumInterval
    nextWalk = max(earliestWalk, min(nextWalk, now + Self.touchDelay))
    pulledForward = true
  }

  /// Brings the next walk forward after the screen changed, no sooner than `minimumInterval` after
  /// the last walk and the budget allow. Returns whether the next walk moved.
  mutating func changed(at now: TimeInterval) -> Bool {
    let target = max(earliestWalk, lastWalk + minimumInterval, now)
    guard target < nextWalk else { return false }
    interval = minimumInterval
    nextWalk = target
    pulledForward = true
    return true
  }

  func delay(from now: TimeInterval) -> TimeInterval { max(0, nextWalk - now) }
}
