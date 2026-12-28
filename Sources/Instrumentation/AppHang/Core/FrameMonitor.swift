/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// How late one frame reached the display, from two display link callbacks in a row.
enum FrameTiming {
  /// The hitch time of the frame shown at `timestamp`, or `nil` when it was on time.
  ///
  /// `expectedInterval` is the display's current frame interval, `targetTimestamp` minus
  /// `timestamp`. A frame shown more than one and a half intervals after the previous one missed
  /// at least one refresh, and its hitch time is the delay past the one interval it should have
  /// taken, as in Apple's "Explore UI animation hitches and the render loop".
  static func hitchTime(previousTimestamp: TimeInterval,
                        timestamp: TimeInterval,
                        expectedInterval: TimeInterval) -> TimeInterval? {
    let interval = timestamp - previousTimestamp
    guard expectedInterval > 0, interval > 1.5 * expectedInterval else {
      return nil
    }
    return interval - expectedInterval
  }
}

#if canImport(UIKit) && !os(watchOS)
  import QuartzCore
  import UIKit

  /// Times every frame with a `CADisplayLink` on the main run loop and reports each hitch.
  ///
  /// A display link that misses a refresh because the main thread was busy fires late, so the gap
  /// between two callbacks is the gap between two frames the main thread could have drawn.
  @MainActor
  final class FrameMonitor {
    private let onHitch: (TimeInterval) -> Void
    private var link: CADisplayLink?
    private var previousTimestamp: CFTimeInterval?

    init(onHitch: @escaping (TimeInterval) -> Void) {
      self.onHitch = onHitch
    }

    func start() {
      let link = CADisplayLink(target: Target(monitor: self), selector: #selector(Target.tick(_:)))
      link.add(to: .main, forMode: .common)
      self.link = link
    }

    func stop() {
      link?.invalidate()
      link = nil
      previousTimestamp = nil
    }

    /// Forgets the last frame, so the gap across a suspension isn't counted as a hitch.
    func reset() {
      previousTimestamp = nil
    }

    fileprivate func tick(_ link: CADisplayLink) {
      defer { previousTimestamp = link.timestamp }
      guard let previousTimestamp,
            let hitch = FrameTiming.hitchTime(previousTimestamp: previousTimestamp,
                                              timestamp: link.timestamp,
                                              expectedInterval: link.targetTimestamp - link.timestamp) else {
        return
      }
      onHitch(hitch)
    }

    /// `CADisplayLink` retains its target, so the monitor is held weakly to let `stop()` free it.
    @MainActor
    private final class Target: NSObject {
      weak var monitor: FrameMonitor?

      init(monitor: FrameMonitor) {
        self.monitor = monitor
      }

      @objc func tick(_ link: CADisplayLink) {
        monitor?.tick(link)
      }
    }
  }
#endif
