/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryAgent
import OpenTelemetryApi
#if canImport(UIKit) && !os(watchOS)
  import UIKit
#endif

/// Starts `OpenTelemetryAgent` when the app finishes launching, with no code in the app.
///
/// Linking this product is enough. It starts the agent only when the app ships a configuration
/// (`opentelemetry-configuration.json`, `.yaml` with `OpenTelemetryAgentYAML`, or the Info.plist
/// `OpenTelemetry` dictionary) or an OTLP endpoint is set (`OTEL_EXPORTER_OTLP_ENDPOINT` in the
/// environment, the launch arguments, or the Info.plist `OpenTelemetryEnvironment` dictionary).
/// Otherwise it does nothing. Info.plist `OpenTelemetryAutoStart` = `NO`, `disabled: true` in the
/// configuration, or `OTEL_SDK_DISABLED=true` keep it off.
enum AgentAutoStart {
  #if canImport(UIKit) && !os(watchOS)
    nonisolated(unsafe) static var observer: NSObjectProtocol?
  #endif

  /// Called before `main`, from the loader's constructor: adds one observer and nothing else.
  static func arm() {
    #if canImport(UIKit) && !os(watchOS)
      guard isAppProcess else { return }
      // A nil queue runs the block as the notification is posted, on the main thread, before
      // UIKit connects the first scene.
      observer = NotificationCenter.default.addObserver(
        forName: UIApplication.didFinishLaunchingNotification, object: nil, queue: nil
      ) { _ in
        let postedAt = Date()
        MainActor.assumeIsolated { startIfConfigured(didFinishLaunchingAt: postedAt) }
      }
    #endif
  }

  /// An app's own process, not an app extension's, a test runner's, or a tool's.
  static var isAppProcess: Bool {
    Bundle.main.bundleURL.pathExtension == "app"
  }

  @MainActor
  static func startIfConfigured(didFinishLaunchingAt: Date) {
    #if canImport(UIKit) && !os(watchOS)
      if let observer { NotificationCenter.default.removeObserver(observer) }
      observer = nil
    #endif
    let bundle = Bundle.main
    if let autoStart = bundle.object(forInfoDictionaryKey: AgentInfoPlistKey.autoStart),
       (autoStart as? Bool) == false || (autoStart as? String)?.lowercased() == "no" || (autoStart as? String)?.lowercased() == "false" {
      return
    }
    let environment = AgentEnvironment(infoPlist: AgentEnvironment.infoPlistEnvironment(bundle))
    guard !environment.isKilled, AgentConfiguration.hasExplicitConfiguration(bundle: bundle, environment: environment) else {
      return
    }
    do {
      let (configuration, source) = try AgentConfiguration.load(bundle: bundle, environment: environment)
      InternalLogger.info("OpenTelemetryAgent starts automatically from \(source.description).")
      try OpenTelemetryAgent.start(configuration, didFinishLaunchingAt: didFinishLaunchingAt)
    } catch {
      InternalLogger.error("OpenTelemetryAgent didn't start automatically: \(error)")
    }
  }
}

@_cdecl("otel_agent_autostart_arm")
package func otelAgentAutoStartArm() {
  AgentAutoStart.arm()
}
