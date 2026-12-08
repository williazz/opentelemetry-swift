import Foundation
import OpenTelemetryApi
import OpenTelemetryProtocolExporterHttp
import OpenTelemetrySdk
import SessionReplay
import Sessions

/// Starts OpenTelemetry session replay from Profitocracy's .NET MAUI AppDelegate, which calls this
/// symbol through `[DllImport("__Internal", EntryPoint = "replay_start")]` on the main thread.
@_cdecl("replay_start")
public func replayStart() {
  ReplayTelemetry.start()
}

/// Configured like the SDK's HackerNewsDemo `Telemetry.swift`: each setting is read from the
/// environment, then from launch-argument `UserDefaults`.
enum ReplayTelemetry {
  nonisolated(unsafe) private(set) static var sessionReplay: SessionReplayInstrumentation?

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
    let text = setting("SESSION_REPLAY_TEXT_MASKING").flatMap(ReplayPrivacy.TextMasking.init(rawValue:)) ?? .all
    let images = setting("SESSION_REPLAY_IMAGES").flatMap(ReplayPrivacy.ImageCapture.init(rawValue:)) ?? .placeholder
    let touches = setting("SESSION_REPLAY_TOUCHES").map { $0 == "on" } ?? SessionReplayConfig().recordsTouches
    return SessionReplayConfig(privacy: ReplayPrivacy(text: text, images: images), recordsTouches: touches)
  }

  static func start() {
    let resource = Resource().merging(other: Resource(attributes: [
      SemanticConventions.Service.name.rawValue: .string(setting("OTEL_SERVICE_NAME") ?? "Profitocracy"),
      SemanticConventions.Service.version.rawValue: .string(
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
      )
    ]))

    SessionManagerProvider.register(sessionManager: SessionManager(configuration: SessionConfig(sessionTimeout: 300)))

    let logExporter = OtlpHttpLogExporter(endpoint: collectorBaseURL.appendingPathComponent("v1/logs"))
    OpenTelemetry.registerLoggerProvider(loggerProvider:
      LoggerProviderBuilder()
        .with(resource: resource)
        .with(processors: [
          SessionLogRecordProcessor(nextProcessor: BatchLogRecordProcessor(logRecordExporter: logExporter))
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
  }
}
