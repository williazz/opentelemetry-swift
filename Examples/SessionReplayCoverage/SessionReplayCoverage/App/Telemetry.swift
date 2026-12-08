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
enum CoverageSettings {
  static func setting(_ name: String) -> String? {
    if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty { return value }
    guard let value = UserDefaults.standard.string(forKey: name), !value.isEmpty else { return nil }
    return value
  }

  /// `COVERAGE_TOUR`: comma-separated family names or screen-id prefixes; every screen when unset.
  static var tour: [String] {
    (setting("COVERAGE_TOUR") ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }

  /// `COVERAGE_DUMP=1` prints the catalog as JSON to stdout at launch, for the scenario generator.
  static var dumpsCatalog: Bool { setting("COVERAGE_DUMP") == "1" }

  /// `COVERAGE_DEBUG=1` outlines every marked region on screen. Never set in measured runs.
  static var outlinesRegions: Bool { setting("COVERAGE_DEBUG") == "1" }

  /// `COVERAGE_AUTO=<seconds>` advances the tour on a timer instead of taps, for local checks.
  static var autoAdvance: Double? { setting("COVERAGE_AUTO").flatMap(Double.init) }
}

enum Telemetry {
  nonisolated(unsafe) private(set) static var sessionReplay: SessionReplayInstrumentation?

  static var collectorBaseURL: URL {
    CoverageSettings.setting("OTEL_EXPORTER_OTLP_ENDPOINT").flatMap(URL.init(string:)) ?? URL(string: "http://localhost:4318")!
  }

  static var replayConfig: SessionReplayConfig {
    let defaults = SessionReplayConfig()
    func flag(_ name: String, _ fallback: Bool) -> Bool { CoverageSettings.setting(name).map { $0 == "on" } ?? fallback }
    let text = CoverageSettings.setting("SESSION_REPLAY_TEXT_MASKING").flatMap(ReplayPrivacy.TextMasking.init(rawValue:)) ?? .all
    let images = CoverageSettings.setting("SESSION_REPLAY_IMAGES").flatMap(ReplayPrivacy.ImageCapture.init(rawValue:)) ?? .placeholder
    return SessionReplayConfig(privacy: ReplayPrivacy(text: text, images: images),
                               minimumInterval: CoverageSettings.setting("SESSION_REPLAY_MIN_INTERVAL").flatMap(Double.init) ?? defaults.minimumInterval,
                               recordsTouches: flag("SESSION_REPLAY_TOUCHES", defaults.recordsTouches),
                               walksOnChange: flag("SESSION_REPLAY_ON_CHANGE", defaults.walksOnChange),
                               capturesAnimations: flag("SESSION_REPLAY_ANIMATIONS", defaults.capturesAnimations),
                               samplesScrolling: flag("SESSION_REPLAY_SCROLL", defaults.samplesScrolling))
  }

  static func start() {
    let resource = DefaultResources().get().merging(other: Resource(attributes: [
      ResourceAttributes.serviceName.rawValue: .string("SessionReplayCoverage"),
      ResourceAttributes.serviceVersion.rawValue: .string("1.0.0"),
    ]))
    SessionManagerProvider.register(sessionManager: SessionManager(configuration: SessionConfig(restorePersistedSession: false)))
    let exporter = OtlpHttpLogExporter(endpoint: collectorBaseURL.appendingPathComponent("v1/logs"))
    OpenTelemetry.registerLoggerProvider(loggerProvider:
      LoggerProviderBuilder()
        .with(resource: resource)
        .with(processors: [SessionLogRecordProcessor(nextProcessor: BatchLogRecordProcessor(logRecordExporter: exporter))])
        .build())
    if CoverageSettings.setting("SESSION_REPLAY") != "off" {
      MainActor.assumeIsolated {
        let replay = SessionReplayInstrumentation(config: replayConfig)
        replay.start()
        sessionReplay = replay
      }
    }
  }
}
