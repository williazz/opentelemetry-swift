/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import MincoreLaunchInstrumentation
import Crash
import Foundation
import OpenTelemetryApi
import OpenTelemetryProtocolExporterCommon
import OpenTelemetryProtocolExporterHttp
import OpenTelemetrySdk
import ResourceExtension
import InteractionInstrumentation
import SessionReplay
import Sessions
import Users
import URLSessionInstrumentation
import Vitals

enum TelemetryConfig {
  static let defaultServiceName = "HackerNewsDemo"
  static let serviceVersion = "1.0.0"

  /// Reads one OTLP setting by its standard name.
  ///
  /// The environment comes first, which is how the integration test runner
  /// points the app at a local collector:
  /// `SIMCTL_CHILD_OTEL_EXPORTER_OTLP_ENDPOINT`. A harness that drives a
  /// device it does not own, such as a cloud simulator, cannot set the
  /// environment of an app the system launches, so the launch arguments come
  /// second: iOS registers every `-name value` pair in `UserDefaults`.
  static func setting(_ name: String) -> String? {
    if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty {
      return value
    }
    guard let value = UserDefaults.standard.string(forKey: name), !value.isEmpty else {
      return nil
    }
    return value
  }

  static let collectorBaseURL: URL = {
    if let value = setting("OTEL_EXPORTER_OTLP_ENDPOINT"), let url = URL(string: value) {
      return url
    }
    return URL(string: "http://localhost:4318")!
  }()

  /// The headers every export carries, as `OTEL_EXPORTER_OTLP_HEADERS`. A
  /// hosted OTLP endpoint authenticates with them, so without them the
  /// exporters only reach a collector the app can trust.
  static let exporterHeaders: [(String, String)]? =
    EnvVarHeaders.attributes(for: setting("OTEL_EXPORTER_OTLP_HEADERS"))

  static let defaultTracesEndpoint = collectorBaseURL.appendingPathComponent("v1/traces")
  static let defaultLogsEndpoint = collectorBaseURL.appendingPathComponent("v1/logs")

  // Values edited in Settings win over the defaults, except in integration
  // test mode where the runner controls the endpoints. Like the session
  // config, they are read once at startup.
  static var serviceName: String {
    if IntegrationTestScenario.isEnabled { return defaultServiceName }
    return OTelConfigStore.serviceName ?? setting("OTEL_SERVICE_NAME") ?? defaultServiceName
  }

  static var tracesEndpoint: URL {
    IntegrationTestScenario.isEnabled ? defaultTracesEndpoint : (OTelConfigStore.tracesEndpoint ?? defaultTracesEndpoint)
  }

  static var logsEndpoint: URL {
    IntegrationTestScenario.isEnabled ? defaultLogsEndpoint : (OTelConfigStore.logsEndpoint ?? defaultLogsEndpoint)
  }
  static let defaultSessionTimeout: TimeInterval = 300

  // The session config is only read when the SessionManager is created and the
  // span/log processors keep the manager they were built with, so edits made
  // in Settings are persisted by SessionConfigStore and applied on next launch.
  static var sessionConfig: SessionConfig {
    IntegrationTestScenario.isEnabled ? IntegrationTestScenario.sessionConfig : SessionConfigStore.load()
  }

  static var crashConfig: KSCrashInstrumentationConfig {
    IntegrationTestScenario.isEnabled ? IntegrationTestScenario.crashConfig : .default
  }

  // The demo itself keeps the instrumentation default; integration launches
  // choose it with `--httpSemanticConvention`.
  /// Session replay settings, read once at launch from the environment or launch arguments:
  /// `SESSION_REPLAY` (`on` or `off`), `SESSION_REPLAY_TEXT_MASKING` (`all`, `inputs` or `none`)
  /// `SESSION_REPLAY_IMAGES` (`placeholder` or `content`) and `SESSION_REPLAY_TOUCHES` (`on` or
  /// `off`). The eval's ablations also read `SESSION_REPLAY_ON_CHANGE`, `SESSION_REPLAY_ANIMATIONS`
  /// and `SESSION_REPLAY_SCROLL` (`on` or `off`) and `SESSION_REPLAY_MIN_INTERVAL` (seconds).
  /// `SESSION_REPLAY_WEB_VIEWS` (`on` or `off`) records web view pages with rrweb.
  /// Replay is on, with the instrumentation's defaults, unless they say otherwise.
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
                               samplesScrolling: flag("SESSION_REPLAY_SCROLL", defaults.samplesScrolling),
                               capturesWebViews: flag("SESSION_REPLAY_WEB_VIEWS", defaults.capturesWebViews))
  }

  static var httpSemanticConvention: HTTPSemanticConvention {
    IntegrationTestScenario.isEnabled ? IntegrationTestScenario.httpSemanticConvention : .old
  }
}

enum Telemetry {
  nonisolated(unsafe) private static var urlSessionInstrumentation: URLSessionInstrumentation?
  nonisolated(unsafe) private(set) static var sessionReplay: SessionReplayInstrumentation?
  nonisolated(unsafe) private(set) static var interaction: InteractionInstrumentation?

  /// The scopes of telemetry about an earlier time, which the Vitals processors would stamp with
  /// readings from now: launch spans start in the past, and a crash is reported on the next launch.
  /// Spelled out because neither instrumentation exports its scope name.
  private static let scopesAboutThePast: Set<String> = ["io.opentelemetry.lifecycle", "io.opentelemetry.kscrash"]

  /// Scopes the Vitals log processor leaves alone: the past, and replay, whose records are frequent
  /// enough that per-record readings would cost more bytes than they explain.
  private static let scopesWithoutVitals = scopesAboutThePast.union([ReplayConstants.instrumentationScope])

  static func start() {
    OpenTelemetry.setDebugEnabled(true)

    let resource = DefaultResources().get().merging(other: Resource(attributes: [
      ResourceAttributes.serviceName.rawValue: .string(TelemetryConfig.serviceName),
      ResourceAttributes.serviceVersion.rawValue: .string(TelemetryConfig.serviceVersion)
    ]))

    SessionManagerProvider.register(sessionManager: SessionManager(configuration: TelemetryConfig.sessionConfig))
    // Registered first, because CPU is measured from when the manager is created.
    VitalsManagerProvider.register(vitalsManager: VitalsManager())

    // Captured once: endpoints edited in Settings only take effect on next
    // launch, so the exporters and the instrumentation filter must agree on
    // the URLs in use now.
    let tracesEndpoint = TelemetryConfig.tracesEndpoint
    let logsEndpoint = TelemetryConfig.logsEndpoint

    let spanExporter = OtlpHttpTraceExporter(endpoint: tracesEndpoint,
                                             envVarHeaders: TelemetryConfig.exporterHeaders)
    OpenTelemetry.registerTracerProvider(tracerProvider:
      TracerProviderBuilder()
        .with(resource: resource)
        .add(spanProcessor: SessionSpanProcessor())
        .add(spanProcessor: UserSpanProcessor())
        .add(spanProcessor: ScopeSkippingSpanProcessor(VitalsSpanProcessor(), skipping: scopesAboutThePast))
        .add(spanProcessor: BatchSpanProcessor(spanExporter: spanExporter))
        .build()
    )

    let logExporter = OtlpHttpLogExporter(endpoint: logsEndpoint,
                                          envVarHeaders: TelemetryConfig.exporterHeaders)
    let batchLogProcessor = BatchLogRecordProcessor(logRecordExporter: logExporter)
    OpenTelemetry.registerLoggerProvider(loggerProvider:
      LoggerProviderBuilder()
        .with(resource: resource)
        .with(processors: [
          SessionLogRecordProcessor(
            nextProcessor: UserLogRecordProcessor(
              nextProcessor: ScopeSkippingLogRecordProcessor(
                VitalsLogRecordProcessor(nextProcessor: batchLogProcessor),
                skipping: scopesWithoutVitals,
                nextProcessor: batchLogProcessor
              )
            )
          )
        ])
        .build()
    )

    SessionEventInstrumentation.install()

    // Installed in didFinishLaunching, before the app first becomes active, so it sees the
    // activation that ends the cold start.
    if !IntegrationTestScenario.installsAppLaunchLate {
      MincoreLaunchInstrumentation.install()
    }

    // Installed after the session manager and logger provider are registered:
    // crashes from the previous run are reported on install, and each crash
    // records the session that was current when it happened.
    KSCrashInstrumentation.install(config: TelemetryConfig.crashConfig)

    // Skip the exporter's own OTLP requests, otherwise every export produces
    // a span that triggers another export.
    urlSessionInstrumentation = URLSessionInstrumentation(configuration: URLSessionInstrumentationConfiguration(
      shouldInstrument: { request in
        guard let url = request.url else { return true }
        return url != tracesEndpoint && url != logsEndpoint
      },
      semanticConvention: TelemetryConfig.httpSemanticConvention
    ))

    // Started here, before the first window: it walks nothing until a scene is in the
    // foreground, and its first record in each session is a full snapshot.
    if TelemetryConfig.replayEnabled && !IntegrationTestScenario.isEnabled {
      MainActor.assumeIsolated {
        let replay = SessionReplayInstrumentation(config: TelemetryConfig.replayConfig)
        replay.start()
        sessionReplay = replay
      }
    }

    // The click-dedup eval turns the Interaction instrumentation on beside replay.
    if TelemetryConfig.setting("INTERACTION_TAPS") == "on" {
      MainActor.assumeIsolated {
        interaction = InteractionInstrumentation()
      }
    }

    // TODO: no app hang instrumentation
    // TODO: no UIKit/SwiftUI view instrumentation
  }
}

/// Passes spans to `processor` unless their scope is one of `skippedScopes`.
final class ScopeSkippingSpanProcessor: SpanProcessor {
  private var processor: SpanProcessor
  private let skippedScopes: Set<String>

  init(_ processor: SpanProcessor, skipping skippedScopes: Set<String>) {
    self.processor = processor
    self.skippedScopes = skippedScopes
  }

  var isStartRequired: Bool { processor.isStartRequired }
  var isEndRequired: Bool { processor.isEndRequired }

  func onStart(parentContext: SpanContext?, span: ReadableSpan) {
    guard !skippedScopes.contains(span.instrumentationScopeInfo.name) else { return }
    processor.onStart(parentContext: parentContext, span: span)
  }

  func onEnd(span: ReadableSpan) {
    guard !skippedScopes.contains(span.instrumentationScopeInfo.name) else { return }
    processor.onEnd(span: span)
  }

  func shutdown(explicitTimeout: TimeInterval?) {
    processor.shutdown(explicitTimeout: explicitTimeout)
  }

  func forceFlush(timeout: TimeInterval?) {
    processor.forceFlush(timeout: timeout)
  }
}

/// Sends log records whose scope is one of `skippedScopes` straight to `nextProcessor`, and the
/// rest through `processor`, which forwards them to `nextProcessor` itself.
final class ScopeSkippingLogRecordProcessor: LogRecordProcessor {
  private let processor: LogRecordProcessor
  private let skippedScopes: Set<String>
  private let nextProcessor: LogRecordProcessor

  init(_ processor: LogRecordProcessor, skipping skippedScopes: Set<String>, nextProcessor: LogRecordProcessor) {
    self.processor = processor
    self.skippedScopes = skippedScopes
    self.nextProcessor = nextProcessor
  }

  func onEmit(logRecord: ReadableLogRecord) {
    let isSkipped = skippedScopes.contains(logRecord.instrumentationScopeInfo.name)
    (isSkipped ? nextProcessor : processor).onEmit(logRecord: logRecord)
  }

  func shutdown(explicitTimeout: TimeInterval?) -> ExportResult {
    processor.shutdown(explicitTimeout: explicitTimeout)
  }

  func forceFlush(explicitTimeout: TimeInterval?) -> ExportResult {
    processor.forceFlush(explicitTimeout: explicitTimeout)
  }
}

// Exporter settings edited from the Settings tab. nil means "use the default".
enum OTelConfigStore {
  private static let serviceNameKey = "HackerNewsDemo.otel.serviceName"
  private static let tracesEndpointKey = "HackerNewsDemo.otel.tracesEndpoint"
  private static let logsEndpointKey = "HackerNewsDemo.otel.logsEndpoint"

  static var serviceName: String? {
    get { nonEmpty(UserDefaults.standard.string(forKey: serviceNameKey)) }
    set { UserDefaults.standard.set(nonEmpty(newValue), forKey: serviceNameKey) }
  }

  static var tracesEndpoint: URL? {
    get { url(forKey: tracesEndpointKey) }
    set { UserDefaults.standard.set(newValue?.absoluteString, forKey: tracesEndpointKey) }
  }

  static var logsEndpoint: URL? {
    get { url(forKey: logsEndpointKey) }
    set { UserDefaults.standard.set(newValue?.absoluteString, forKey: logsEndpointKey) }
  }

  static func reset() {
    [serviceNameKey, tracesEndpointKey, logsEndpointKey].forEach {
      UserDefaults.standard.removeObject(forKey: $0)
    }
  }

  private static func nonEmpty(_ value: String?) -> String? {
    guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
    return value
  }

  private static func url(forKey key: String) -> URL? {
    nonEmpty(UserDefaults.standard.string(forKey: key)).flatMap(URL.init(string:))
  }
}

// Session settings edited from the Settings tab. Read once at startup by
// TelemetryConfig.sessionConfig.
enum SessionConfigStore {
  private static let timeoutKey = "HackerNewsDemo.session.timeout"
  private static let maxLifetimeKey = "HackerNewsDemo.session.maxLifetime"
  private static let restoreKey = "HackerNewsDemo.session.restorePersistedSession"

  static func load() -> SessionConfig {
    let defaults = UserDefaults.standard
    let builder = SessionConfig.builder()
    let timeout = defaults.double(forKey: timeoutKey)
    builder.with(sessionTimeout: timeout > 0 ? timeout : TelemetryConfig.defaultSessionTimeout)
    let maxLifetime = defaults.double(forKey: maxLifetimeKey)
    builder.with(maxLifetime: maxLifetime > 0 ? maxLifetime : nil)
    if defaults.object(forKey: restoreKey) != nil {
      builder.with(restorePersistedSession: defaults.bool(forKey: restoreKey))
    }
    return builder.build()
  }

  static func save(sessionTimeout: TimeInterval, maxLifetime: TimeInterval?, restorePersistedSession: Bool) {
    let defaults = UserDefaults.standard
    defaults.set(sessionTimeout, forKey: timeoutKey)
    if let maxLifetime {
      defaults.set(maxLifetime, forKey: maxLifetimeKey)
    } else {
      defaults.removeObject(forKey: maxLifetimeKey)
    }
    defaults.set(restorePersistedSession, forKey: restoreKey)
  }
}
