/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// When to walk the view tree next. Walks run at `minimumInterval` while the screen changes,
/// back off towards `maximumInterval` while it does not, come early after a touch, and stretch
/// whenever a walk's main-thread time would exceed the budget.
struct ReplayScheduler {
  let minimumInterval: TimeInterval
  let maximumInterval: TimeInterval
  let mainThreadBudget: Double
  static let backoff = 1.5
  static let touchDelay: TimeInterval = 0.1

  private(set) var interval: TimeInterval
  private(set) var nextWalk: TimeInterval
  private var earliestWalk: TimeInterval
  private var lastWalk: TimeInterval

  init(config: SessionReplayConfig, now: TimeInterval) {
    minimumInterval = config.minimumInterval
    maximumInterval = config.maximumInterval
    mainThreadBudget = config.mainThreadBudget
    interval = config.minimumInterval
    nextWalk = now
    earliestWalk = now
    lastWalk = -.infinity
  }

  /// Records a walk that started at `start`, took `duration` seconds of main-thread time and found
  /// a change or not, and schedules the next one.
  mutating func walked(at start: TimeInterval, duration: TimeInterval, changed: Bool) {
    lastWalk = start
    interval = changed ? minimumInterval : min(maximumInterval, interval * Self.backoff)
    earliestWalk = start + duration / mainThreadBudget
    nextWalk = max(start + interval, earliestWalk)
  }

  /// Brings the next walk forward after a touch, never earlier than the budget allows.
  mutating func touched(at now: TimeInterval) {
    interval = minimumInterval
    nextWalk = max(earliestWalk, min(nextWalk, now + Self.touchDelay))
  }

  /// Brings the next walk forward after the screen changed, no sooner than `minimumInterval` after
  /// the last walk and the budget allow. Returns whether the next walk moved.
  mutating func changed(at now: TimeInterval) -> Bool {
    let target = max(earliestWalk, lastWalk + minimumInterval, now)
    guard target < nextWalk else { return false }
    interval = minimumInterval
    nextWalk = target
    return true
  }

  func delay(from now: TimeInterval) -> TimeInterval { max(0, nextWalk - now) }
}
