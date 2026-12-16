/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// One late frame in a window scene's UI updates.
struct UpdateHitch: Equatable, Sendable {
  /// How much later than one frame interval after the previous update the frame came.
  let duration: TimeInterval
  /// The display refreshes the app produced no frame for.
  let missedFrames: Int
  /// Whether the previous update ran past its completion deadline and took more than half a frame
  /// to get there, so the update itself made the frame late rather than other work on the main
  /// thread.
  let isCommit: Bool
  let frameInterval: TimeInterval
  /// The shortest gap between updates the scene has had, the fastest the display refreshed it.
  let refreshInterval: TimeInterval
}

/// Finds the late frames in one window scene's sequence of UI updates, from the timing UIKit
/// gives each update and when the main thread slept.
///
/// Each update is for the display refresh at its model time, and the next one is due one frame
/// interval later. The frame interval is UIKit's completion deadline less the model time, but
/// never shorter than a 60 Hz frame: on a ProMotion iPhone the deadline is one 120 Hz refresh
/// after the model time even for an app the system holds to 60 Hz, which is every app without
/// `CADisableMinimumFrameDurationOnPhone`. An app drawing faster than 60 Hz has its
/// lateness counted in 60 Hz frames, as OpenTelemetry Android counts slow renders past 16 ms. A frame is late when the next update's model time is more than one and a half
/// intervals after the previous one, the rule Apple's Hitches template and the eval's truth use.
///
/// UIKit only runs an update when something asked for one, so a gap can also mean the app had
/// nothing to draw. Those gaps are told apart by the main thread: an update that is due runs at
/// the first display refresh that finds the main thread free, so a main thread that slept across
/// a refresh in the gap was not holding a frame back. Only a gap the main thread was busy through
/// is a hitch. A change made at the end of work on a static screen is drawn on time by this rule,
/// as no earlier frame was waiting for it.
///
/// Every call is on the main thread.
struct UpdateSequence {
  private static let tolerance: TimeInterval = 0.001
  static let minimumFrameInterval: TimeInterval = 1.0 / 60

  /// The shortest gap between consecutive updates so far.
  private(set) var refreshInterval: TimeInterval = .infinity

  private var lastModelTime: TimeInterval?
  private var frameInterval: TimeInterval = 0
  /// The first display refresh since the last update at which the main thread was asleep.
  private var firstIdleRefresh: TimeInterval?
  private var lastCommitWasLate = false

  /// The main thread slept from `start` to `end`, on the same clock as the updates' model times.
  mutating func mainThreadSlept(from start: TimeInterval, to end: TimeInterval) {
    guard let lastModelTime, frameInterval > 0, firstIdleRefresh == nil else {
      return
    }
    let index = max(1, ((start + Self.tolerance - lastModelTime) / frameInterval).rounded(.up))
    let refresh = lastModelTime + index * frameInterval
    if end > refresh + Self.tolerance {
      firstIdleRefresh = refresh
    }
  }

  /// An update began for the display refresh at `modelTime`. Returns the hitch it ends, if its
  /// frame is late.
  /// `deadline` is UIKit's completion deadline for the update.
  mutating func updateBegan(modelTime: TimeInterval, deadline: TimeInterval) -> UpdateHitch? {
    defer {
      lastModelTime = modelTime
      frameInterval = max(deadline - modelTime, Self.minimumFrameInterval)
      firstIdleRefresh = nil
      lastCommitWasLate = false
    }
    guard let lastModelTime, frameInterval > 0 else {
      return nil
    }
    let gap = modelTime - lastModelTime
    if gap > Self.tolerance {
      refreshInterval = min(refreshInterval, gap)
    }
    guard gap > 1.5 * frameInterval else {
      return nil
    }
    if let firstIdleRefresh, firstIdleRefresh < modelTime - frameInterval / 2 {
      return nil
    }
    return UpdateHitch(duration: gap - frameInterval,
                       missedFrames: Int((gap / frameInterval).rounded()) - 1,
                       isCommit: lastCommitWasLate,
                       frameInterval: frameInterval,
                       refreshInterval: refreshInterval)
  }

  /// The update that began at `updateStart` ended its Core Animation commit at `end`. It made the
  /// next frame late itself if it ended past one frame interval after its model time and took more
  /// than half a frame: an update that starts late, behind other work, can miss its deadline in a
  /// few microseconds.
  mutating func commitEnded(at end: TimeInterval, updateStart: TimeInterval) {
    guard let lastModelTime else {
      return
    }
    lastCommitWasLate = end > lastModelTime + frameInterval && end - updateStart > frameInterval / 2
  }

  /// Forgets the last update, so the gap across a suspension or a scene leaving the screen isn't
  /// read as a hitch.
  mutating func reset() {
    self = UpdateSequence()
  }
}

/// The late frames, UI updates and Core Animation commit time from the first hitch over the next
/// `period`, ready to be reported as `app.jank`.
struct Jank: Equatable, Sendable {
  /// Late frames, other than frozen ones.
  let slowFrameCount: Int
  /// Late frames that took `JankWindow.frozenThreshold` or longer.
  let frozenFrameCount: Int
  /// The shortest frame counted as late: one and a half frame intervals.
  let slowThreshold: TimeInterval
  let period: TimeInterval
  let hitchTime: TimeInterval
  let maxHitchTime: TimeInterval
  let missedFrameCount: Int
  let commitHitchCount: Int
  let updateCount: Int
  let commitTime: TimeInterval
  /// The shortest gap between updates, the fastest the display refreshed the app.
  let refreshInterval: TimeInterval
}

/// Adds up hitches, updates and commit time into windows that open at a hitch and close `period`
/// later, so a janky stretch is reported once per period and a smooth one not at all.
///
/// The main thread adds; the watchdog thread closes due windows. Both take one uncontended lock.
final class JankWindow: @unchecked Sendable {
  /// Matches the 5 s example of OpenTelemetry's `app.jank.period`. One event per period caps a
  /// screen that hitches without pause at 24 events a minute, both thresholds included.
  static let period: TimeInterval = 5
  /// OpenTelemetry Android's frozen frame threshold.
  static let frozenThreshold: TimeInterval = 0.7

  private struct Totals {
    let start: TimeInterval
    var slowFrameCount = 0
    var frozenFrameCount = 0
    var hitchTime: TimeInterval = 0
    var maxHitchTime: TimeInterval = 0
    var missedFrameCount = 0
    var commitHitchCount = 0
    var updateCount = 0
    var commitTime: TimeInterval = 0
    var frameInterval: TimeInterval = 0
    var refreshInterval: TimeInterval = .infinity
  }

  private let lock = NSLock()
  private var totals: Totals?

  /// An update began; counted only inside an open window. Call after `addHitch(_:at:)` for the
  /// update that ends a hitch, so the update that opens a window is counted in it.
  func addUpdate() {
    lock.withLock { totals?.updateCount += 1 }
  }

  func addCommit(duration: TimeInterval) {
    lock.withLock { totals?.commitTime += duration }
  }

  /// A frame came late at `time`, opening a window if none is open.
  func addHitch(_ hitch: UpdateHitch, at time: TimeInterval) {
    lock.withLock {
      var window = totals ?? Totals(start: time)
      if hitch.duration + hitch.frameInterval >= Self.frozenThreshold {
        window.frozenFrameCount += 1
      } else {
        window.slowFrameCount += 1
      }
      window.hitchTime += hitch.duration
      window.maxHitchTime = max(window.maxHitchTime, hitch.duration)
      window.missedFrameCount += hitch.missedFrames
      window.commitHitchCount += hitch.isCommit ? 1 : 0
      window.frameInterval = max(window.frameInterval, hitch.frameInterval)
      window.refreshInterval = min(window.refreshInterval, hitch.refreshInterval)
      totals = window
    }
  }

  /// The open window, if it has lasted `period` by `now`.
  func closeIfDue(now: TimeInterval) -> Jank? {
    lock.withLock {
      guard let totals, now - totals.start >= Self.period else {
        return nil
      }
      return close(totals, period: Self.period)
    }
  }

  /// The open window, closed early at `now`, as the app leaves the foreground.
  func closeNow(now: TimeInterval) -> Jank? {
    lock.withLock {
      guard let totals else {
        return nil
      }
      return close(totals, period: min(Self.period, max(0, now - totals.start)))
    }
  }

  /// Call while holding `lock`.
  private func close(_ window: Totals, period: TimeInterval) -> Jank {
    totals = nil
    return Jank(slowFrameCount: window.slowFrameCount,
                frozenFrameCount: window.frozenFrameCount,
                slowThreshold: 1.5 * window.frameInterval,
                period: period,
                hitchTime: window.hitchTime,
                maxHitchTime: window.maxHitchTime,
                missedFrameCount: window.missedFrameCount,
                commitHitchCount: window.commitHitchCount,
                updateCount: window.updateCount,
                commitTime: window.commitTime,
                refreshInterval: window.refreshInterval)
  }
}
