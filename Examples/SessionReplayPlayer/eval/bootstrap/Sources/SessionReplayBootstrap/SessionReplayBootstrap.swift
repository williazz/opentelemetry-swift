/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
import OpenTelemetryProtocolExporterCommon
import OpenTelemetryProtocolExporterHttp
import OpenTelemetrySdk
import SessionReplay
import Sessions
import UIKit

/// Starts OpenTelemetry session replay for a host app that can't import Swift, configured like the
/// SDK's HackerNewsDemo `Telemetry.swift`: each setting is read from the environment, then from
/// launch-argument `UserDefaults`.
///
/// Call it once on the main thread, first in `application(_:didFinishLaunchingWithOptions:)`:
/// from C or a .NET `[DllImport("__Internal")]` as `session_replay_bootstrap_start()`, or from
/// Objective-C as `[SessionReplayBootstrap start]`.
@objc(SessionReplayBootstrap)
public final class SessionReplayBootstrap: NSObject {
  nonisolated(unsafe) private(set) static var sessionReplay: SessionReplayInstrumentation?
  nonisolated(unsafe) private static var started = false

  static func setting(_ name: String) -> String? {
    if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty {
      return value
    }
    guard let value = UserDefaults.standard.string(forKey: name), !value.isEmpty else {
      return nil
    }
    return value
  }

  static var collectorBaseURL: URL {
    if let value = setting("OTEL_EXPORTER_OTLP_ENDPOINT"), let url = URL(string: value) {
      return url
    }
    return URL(string: "http://localhost:4318")!
  }

  static var replayEnabled: Bool { setting("SESSION_REPLAY") != "off" }

  static var replayConfig: SessionReplayConfig {
    let defaults = SessionReplayConfig()
    func flag(_ name: String, _ fallback: Bool) -> Bool { setting(name).map { $0 == "on" } ?? fallback }
    let text = setting("SESSION_REPLAY_TEXT_MASKING").flatMap(ReplayPrivacy.TextMasking.init(rawValue:)) ?? .all
    let images = setting("SESSION_REPLAY_IMAGES").flatMap(ReplayPrivacy.ImageCapture.init(rawValue:)) ?? .placeholder
    return SessionReplayConfig(privacy: ReplayPrivacy(text: text, images: images),
                               minimumInterval: setting("SESSION_REPLAY_MIN_INTERVAL").flatMap(Double.init) ?? defaults.minimumInterval,
                               recordsTouches: flag("SESSION_REPLAY_TOUCHES", defaults.recordsTouches),
                               walksOnChange: flag("SESSION_REPLAY_ON_CHANGE", defaults.walksOnChange),
                               capturesAnimations: flag("SESSION_REPLAY_ANIMATIONS", defaults.capturesAnimations),
                               samplesScrolling: flag("SESSION_REPLAY_SCROLL", defaults.samplesScrolling))
  }

  @objc public static func start() {
    guard !started else { return }
    started = true

    let serviceName = setting("OTEL_SERVICE_NAME")
      ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "app"
    let resource = Resource().merging(other: Resource(attributes: [
      SemanticConventions.Service.name.rawValue: .string(serviceName),
      SemanticConventions.Service.version.rawValue: .string(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"),
    ]))

    SessionManagerProvider.register(sessionManager: SessionManager(configuration: SessionConfig(sessionTimeout: 300)))

    let logExporter = OtlpHttpLogExporter(endpoint: collectorBaseURL.appendingPathComponent("v1/logs"),
                                          envVarHeaders: EnvVarHeaders.attributes(for: setting("OTEL_EXPORTER_OTLP_HEADERS")))
    OpenTelemetry.registerLoggerProvider(loggerProvider:
      LoggerProviderBuilder()
        .with(resource: resource)
        .with(processors: [
          SessionLogRecordProcessor(nextProcessor: BatchLogRecordProcessor(logRecordExporter: logExporter)),
        ])
        .build()
    )

    SessionEventInstrumentation.install()

    if replayEnabled {
      MainActor.assumeIsolated {
        let replay = SessionReplayInstrumentation(config: replayConfig)
        replay.start()
        sessionReplay = replay
      }
    }

    if setting("SESSION_REPLAY_VIEW_HISTOGRAM") == "on" {
      ViewHistogram.schedule()
    }
  }
}

@_cdecl("session_replay_bootstrap_start")
public func sessionReplayBootstrapStart() {
  SessionReplayBootstrap.start()
}
