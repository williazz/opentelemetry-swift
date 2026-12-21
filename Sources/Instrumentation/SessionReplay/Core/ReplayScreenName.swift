/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// The current screen name the Screen instrumentation last announced, or `nil` when that module
/// isn't installed or hasn't announced one since replay started.
final class ReplayScreenName: @unchecked Sendable {
  private let lock = NSLock()
  private var name: String?
  private var observer: NSObjectProtocol?
  private let center: NotificationCenter

  init(center: NotificationCenter = .default) {
    self.center = center
    observer = center.addObserver(forName: ReplayConstants.screenChangeNotification, object: nil, queue: nil) { [weak self] note in
      guard let self, let name = note.object as? String else { return }
      lock.withLock { self.name = name }
    }
  }

  var current: String? { lock.withLock { name } }

  deinit {
    if let observer { center.removeObserver(observer) }
  }
}
