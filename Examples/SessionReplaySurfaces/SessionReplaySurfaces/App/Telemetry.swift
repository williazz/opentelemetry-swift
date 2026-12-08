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

/// Launch settings, read from the environment first and then from launch-argument `UserDefaults`,
/// as `Examples/HackerNewsDemo` does, so `drive/run.py --launch-env` works unchanged.
enum Settings {
  static func setting(_ name: String) -> String? {
    if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty { return value }
    guard let value = UserDefaults.standard.string(forKey: name), !value.isEmpty else { return nil }
    return value
  }

  /// `SURFACES_TOUR`: comma-separated screen ids; every screen when unset.
  static var tour: [String] {
    (setting("SURFACES_TOUR") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  /// `SURFACES_AUTO=<seconds>` advances the tour on a timer instead of taps on Next.
  static var autoAdvance: Double? { setting("SURFACES_AUTO").flatMap(Double.init) }
}

enum Telemetry {
  nonisolated(unsafe) private(set) static var sessionReplay: SessionReplayInstrumentation?

  static var collectorBaseURL: URL {
    Settings.setting("OTEL_EXPORTER_OTLP_ENDPOINT").flatMap(URL.init(string:)) ?? URL(string: "http://localhost:4318")!
  }

  static var replayConfig: SessionReplayConfig {
    let defaults = SessionReplayConfig()
    func flag(_ name: String, _ fallback: Bool) -> Bool { Settings.setting(name).map { $0 == "on" } ?? fallback }
    let privacy = ReplayPrivacy(
      text: Settings.setting("SESSION_REPLAY_TEXT_MASKING").flatMap(ReplayPrivacy.TextMasking.init(rawValue:)) ?? .all,
      images: Settings.setting("SESSION_REPLAY_IMAGES").flatMap(ReplayPrivacy.ImageCapture.init(rawValue:)) ?? .placeholder,
      maps: Settings.setting("SESSION_REPLAY_MAPS").flatMap(ReplayPrivacy.MapCapture.init(rawValue:)) ?? .placeholder,
      video: Settings.setting("SESSION_REPLAY_VIDEO").flatMap(ReplayPrivacy.VideoCapture.init(rawValue:)) ?? .state,
      surfaces: Settings.setting("SESSION_REPLAY_SURFACES").flatMap(ReplayPrivacy.SurfaceCapture.init(rawValue:)) ?? .placeholder)
    return SessionReplayConfig(privacy: privacy,
                               minimumInterval: Settings.setting("SESSION_REPLAY_MIN_INTERVAL").flatMap(Double.init) ?? defaults.minimumInterval,
                               recordsTouches: flag("SESSION_REPLAY_TOUCHES", defaults.recordsTouches),
                               walksOnChange: flag("SESSION_REPLAY_ON_CHANGE", defaults.walksOnChange),
                               capturesAnimations: flag("SESSION_REPLAY_ANIMATIONS", defaults.capturesAnimations),
                               samplesScrolling: flag("SESSION_REPLAY_SCROLL", defaults.samplesScrolling),
                               surfaceSnapshotInterval: Settings.setting("SESSION_REPLAY_SURFACE_INTERVAL").flatMap(Double.init)
                                 ?? defaults.surfaceSnapshotInterval)
  }

  static func start() {
    let resource = Resource(attributes: [
      ResourceAttributes.serviceName.rawValue: .string("SessionReplaySurfaces"),
      ResourceAttributes.serviceVersion.rawValue: .string("1.0.0"),
    ])
    SessionManagerProvider.register(sessionManager: SessionManager(configuration: SessionConfig(restorePersistedSession: false)))
    let exporter = OtlpHttpLogExporter(endpoint: collectorBaseURL.appendingPathComponent("v1/logs"))
    OpenTelemetry.registerLoggerProvider(loggerProvider:
      LoggerProviderBuilder()
        .with(resource: resource)
        .with(processors: [SessionLogRecordProcessor(nextProcessor: BatchLogRecordProcessor(logRecordExporter: exporter))])
        .build())
    if Settings.setting("SESSION_REPLAY") != "off" {
      MainActor.assumeIsolated {
        let replay = SessionReplayInstrumentation(config: replayConfig)
        replay.start()
        sessionReplay = replay
      }
    }
  }
}
