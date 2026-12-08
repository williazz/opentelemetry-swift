/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
import UIKit

/// Debug aid behind `SESSION_REPLAY_VIEW_HISTOGRAM=on`: every 5 s for the first 3 minutes, counts
/// the classes of every view in the app's windows and of every layer no view owns, and emits the
/// histogram as a `session_replay.view_histogram` log record when it changed. Each class maps to
/// its nearest system superclass, so a framework's own views show what UIKit type they are.
enum ViewHistogram {
  private static let interval: TimeInterval = 5
  private static let duration: TimeInterval = 180
  nonisolated(unsafe) private static var lastBody = ""

  static func schedule() {
    let start = Date()
    Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { timer in
      MainActor.assumeIsolated { emitIfChanged() }
      if Date().timeIntervalSince(start) > duration { timer.invalidate() }
    }
  }

  @MainActor
  private static func emitIfChanged() {
    var views: [String: Int] = [:]
    var layers: [String: Int] = [:]
    var system: [String: String] = [:]
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
    for window in windows {
      count(window, views: &views, layers: &layers, system: &system)
    }
    let body: [String: Any] = ["views": views, "orphan_layers": layers, "system_superclass": system]
    guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]),
          let json = String(data: data, encoding: .utf8), json != lastBody else { return }
    lastBody = json
    NSLog("SessionReplayBootstrap view histogram: %@", json)
    OpenTelemetry.instance.loggerProvider
      .get(instrumentationScopeName: "session-replay-bootstrap")
      .logRecordBuilder()
      .setEventName("session_replay.view_histogram")
      .setBody(.string(json))
      .emit()
  }

  @MainActor
  private static func count(_ view: UIView, views: inout [String: Int], layers: inout [String: Int],
                            system: inout [String: String]) {
    let name = NSStringFromClass(type(of: view))
    views[name, default: 0] += 1
    if system[name] == nil { system[name] = nearestSystemClass(type(of: view)) }
    countOrphanLayers(view.layer, owner: view, layers: &layers, system: &system)
    for subview in view.subviews {
      count(subview, views: &views, layers: &layers, system: &system)
    }
  }

  private static func countOrphanLayers(_ layer: CALayer, owner: UIView, layers: inout [String: Int],
                                        system: inout [String: String]) {
    let layerName = NSStringFromClass(type(of: layer))
    if layer === owner.layer {
      let key = "layer:" + layerName
      if system[key] == nil { system[key] = nearestSystemClass(type(of: layer)) }
    }
    for sublayer in layer.sublayers ?? [] where !(sublayer.delegate is UIView) {
      let name = NSStringFromClass(type(of: sublayer))
      layers[name, default: 0] += 1
      if system[name] == nil { system[name] = nearestSystemClass(type(of: sublayer)) }
      countOrphanLayers(sublayer, owner: owner, layers: &layers, system: &system)
    }
  }

  private static func nearestSystemClass(_ cls: AnyClass) -> String {
    let appPath = Bundle.main.bundlePath
    var current: AnyClass? = cls
    while let c = current {
      if !Bundle(for: c).bundlePath.hasPrefix(appPath) { return NSStringFromClass(c) }
      current = class_getSuperclass(c)
    }
    return NSStringFromClass(cls)
  }
}
