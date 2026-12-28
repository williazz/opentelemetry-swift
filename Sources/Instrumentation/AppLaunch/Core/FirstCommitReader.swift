/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(Darwin)
  import Foundation
  import InstrumentationCommon

  /// Reads the end of the first Core Animation commit after the app enters the foreground. UIKit
  /// commits that frame before it returns from handling the event that brought the app to the
  /// foreground, so the frame has been committed once the main thread finishes handling that event.
  /// On the iOS 27 simulator this read ends 0.4 to 1.7 ms after Apple's launch measurement does.
  ///
  /// `arm` is called on each event that brings the app to the foreground, and a read started when
  /// the app becomes active reports the time the latest armed event finished, without waiting for
  /// another frame.
  final class FirstCommitReader: FirstFrameReader, @unchecked Sendable {
    private let afterCurrentEvent: @Sendable (@escaping @Sendable () -> Void) -> Void
    private let now: @Sendable () -> Date
    // Guards every `_` property below.
    private let lock = NSLock()
    // Identifies the latest `arm`, so an earlier one that finishes late reports nothing.
    private var _generation = 0
    private var _isArmed = false
    private var _commitTime: Date?
    private var _completion: ((Date) -> Void)?

    init(afterCurrentEvent: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void,
         now: @escaping @Sendable () -> Date) {
      self.afterCurrentEvent = afterCurrentEvent
      self.now = now
    }

    /// Takes the frame committed while the main thread handles the current event, replacing any
    /// frame taken for an earlier event.
    func arm() {
      let generation: Int = lock.withLock {
        _generation += 1
        _isArmed = true
        _commitTime = nil
        return _generation
      }
      afterCurrentEvent { [self] in
        let time = now()
        let completion: ((Date) -> Void)? = lock.withLock {
          guard _generation == generation, _isArmed, _commitTime == nil else { return nil }
          _commitTime = time
          defer { _completion = nil }
          return _completion
        }
        completion?(time)
      }
    }

    /// Forgets the frame, because the app left the foreground.
    func disarm() {
      lock.withLock {
        _generation += 1
        _isArmed = false
        _commitTime = nil
        _completion = nil
      }
    }

    /// Reports the frame taken since the last `arm`, at once if it has been committed. Without an
    /// `arm`, it takes the frame committed while the current event is handled.
    @discardableResult
    func readFirstFrame(_ completion: @escaping (Date) -> Void) -> FirstFrameRead {
      enum State {
        case committed(Date)
        case waiting(generation: Int, isArmed: Bool)
      }
      let state: State = lock.withLock {
        if let time = _commitTime { return .committed(time) }
        _completion = completion
        return .waiting(generation: _generation, isArmed: _isArmed)
      }
      switch state {
      case let .committed(time):
        completion(time)
        return Read(reader: self, generation: nil)
      case let .waiting(generation, isArmed):
        guard !isArmed else { return Read(reader: self, generation: generation) }
        arm()
        return Read(reader: self, generation: generation + 1)
      }
    }

    private func cancel(generation: Int) {
      lock.withLock {
        guard _generation == generation else { return }
        _completion = nil
      }
    }

    private struct Read: FirstFrameRead {
      let reader: FirstCommitReader
      let generation: Int?

      func cancel() {
        generation.map(reader.cancel(generation:))
      }
    }
  }
#endif
