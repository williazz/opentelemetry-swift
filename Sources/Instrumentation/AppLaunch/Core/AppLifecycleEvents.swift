/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(Darwin) && ((canImport(UIKit) && !os(watchOS)) || canImport(AppKit))
  import Foundation
  import OpenTelemetryApi

  /// Emits a `device.app.lifecycle` event with `ios.app.state` for each lifecycle notification
  /// the app posts, timestamped when the notification was posted.
  final class AppLifecycleEvents: @unchecked Sendable {
    static let eventName = "device.app.lifecycle"

    private let notificationCenter: NotificationCenter
    private let states: [AppLaunchRuntime.LifecycleState]
    private let now: @Sendable () -> Date
    // Guards `_observers`.
    private let lock = NSLock()
    private var _observers: [NSObjectProtocol] = []

    init(dependencies: AppLaunchRuntime.Dependencies) {
      notificationCenter = dependencies.notificationCenter
      states = dependencies.lifecycleStates
      now = dependencies.now
    }

    func start() {
      // A nil queue runs the block synchronously on the posting thread, so each event carries the
      // time UIKit posted the notification rather than when a queue got to it.
      let observers = states.map { state in
        notificationCenter.addObserver(forName: state.notification, object: nil, queue: nil) { [self] _ in
          emit(state.value, at: now())
        }
      }
      lock.withLock { _observers = observers }
    }

    func stop() {
      let observers = lock.withLock {
        defer { _observers = [] }
        return _observers
      }
      observers.forEach(notificationCenter.removeObserver)
    }

    private func emit(_ state: String, at time: Date) {
      OpenTelemetry.instance.loggerProvider
        .get(instrumentationScopeName: AppLaunchRuntime.instrumentationScope)
        .logRecordBuilder()
        .setEventName(Self.eventName)
        .setTimestamp(time)
        .setAttributes([SemanticConventions.Ios.appState.rawValue: .string(state)])
        .emit()
    }
  }
#endif
