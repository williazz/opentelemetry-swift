import Flutter
import Foundation
import OpenTelemetryApi
import OpenTelemetryProtocolExporterHttp
import OpenTelemetrySdk
import SessionReplay
import Sessions
import UIKit

/// Starts OpenTelemetry logs, sessions and session replay when the engine registers plugins, with
/// the settings Examples/HackerNewsDemo's Telemetry.swift reads: `OTEL_EXPORTER_OTLP_ENDPOINT`,
/// `OTEL_SERVICE_NAME`, `SESSION_REPLAY`, `SESSION_REPLAY_TEXT_MASKING`, `SESSION_REPLAY_IMAGES`,
/// `SESSION_REPLAY_TOUCHES` and `SESSION_REPLAY_WEB_VIEWS`, from the environment or launch
/// arguments. Emits the Dart side's frame-timing windows as `eval.flutter.frames` log records.
public final class OtelEvalTelemetryPlugin: NSObject, FlutterPlugin {
  private static var started = false
  private static var sessionReplay: SessionReplayInstrumentation?
  private static var channels: [FlutterMethodChannel] = []

  public static func register(with registrar: FlutterPluginRegistrar) {
    MainActor.assumeIsolated { start() }
    let channel = FlutterMethodChannel(name: "otel.eval", binaryMessenger: registrar.messenger())
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setting":
        result((call.arguments as? String).flatMap(setting))
      case "frames":
        if let window = call.arguments as? [String: Any] { emitFrames(window) }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    channels.append(channel)
  }

  static func setting(_ name: String) -> String? {
    if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty { return value }
    guard let value = UserDefaults.standard.string(forKey: name), !value.isEmpty else { return nil }
    return value
  }

  @MainActor
  static func start() {
    guard !started else { return }
    started = true
    let endpoint = setting("OTEL_EXPORTER_OTLP_ENDPOINT").flatMap(URL.init(string:)) ?? URL(string: "http://localhost:4318")!
    let resource = Resource().merging(other: Resource(attributes: [
      ResourceAttributes.serviceName.rawValue: .string(setting("OTEL_SERVICE_NAME") ?? (Bundle.main.bundleIdentifier ?? "flutter-app")),
      ResourceAttributes.serviceVersion.rawValue: .string(
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
      ),
    ]))
    SessionManagerProvider.register(sessionManager: SessionManager(configuration: SessionConfig(sessionTimeout: 300)))
    let exporter = OtlpHttpLogExporter(endpoint: endpoint.appendingPathComponent("v1/logs"))
    OpenTelemetry.registerLoggerProvider(loggerProvider:
      LoggerProviderBuilder()
        .with(resource: resource)
        .with(processors: [SessionLogRecordProcessor(nextProcessor: BatchLogRecordProcessor(logRecordExporter: exporter))])
        .build()
    )
    SessionEventInstrumentation.install()
    guard setting("SESSION_REPLAY") != "off" else { return }
    let text = setting("SESSION_REPLAY_TEXT_MASKING").flatMap(ReplayPrivacy.TextMasking.init(rawValue:)) ?? .all
    let images = setting("SESSION_REPLAY_IMAGES").flatMap(ReplayPrivacy.ImageCapture.init(rawValue:)) ?? .placeholder
    let touches = setting("SESSION_REPLAY_TOUCHES").map { $0 == "on" } ?? SessionReplayConfig().recordsTouches
    let webViews = setting("SESSION_REPLAY_WEB_VIEWS").map { $0 == "on" } ?? SessionReplayConfig().capturesWebViews
    let replay = SessionReplayInstrumentation(config: SessionReplayConfig(privacy: ReplayPrivacy(text: text, images: images),
                                                                          recordsTouches: touches, capturesWebViews: webViews))
    replay.start()
    sessionReplay = replay
  }

  static func emitFrames(_ window: [String: Any]) {
    var attributes: [String: AttributeValue] = [:]
    for (key, value) in window {
      if let list = value as? [NSNumber] {
        attributes["eval.\(key)"] = .array(AttributeArray(values: list.map { .int($0.intValue) }))
      } else if let number = value as? NSNumber {
        attributes["eval.\(key)"] = .int(number.intValue)
      }
    }
    OpenTelemetry.instance.loggerProvider.get(instrumentationScopeName: "replay.eval")
      .logRecordBuilder()
      .setEventName("eval.flutter.frames")
      .setAttributes(attributes)
      .emit()
  }
}
