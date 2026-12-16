/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import MincoreLaunchInstrumentation
import OpenTelemetryAgent
import AppHang
import Combine
import Crash
import Foundation
import OpenTelemetryApi
import OpenTelemetryProtocolExporterCommon
import OpenTelemetryProtocolExporterHttp
import OpenTelemetrySdk
import ResourceExtension
import ScreenInstrumentation
import InteractionInstrumentation
import SignPostIntegration
import MetricKitInstrumentation
import NetworkStatus
import SessionReplay
import Sessions
import Users
import UIKit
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

  // Screen instrumentation reads these at install, so edits made in Settings are persisted by
  // ScreenConfigStore and applied on next launch.
  static var screenConfig: ScreenConfigStore.Values {
    IntegrationTestScenario.isEnabled ? ScreenConfigStore.Values() : ScreenConfigStore.load()
  }

  static var screenInstrumentationConfiguration: ScreenInstrumentationConfiguration {
    let config = screenConfig
    return ScreenInstrumentationConfiguration(
      recordsNavigation: config.recordsNavigation,
      recordsTimeToFirstDraw: config.recordsTimeToFirstDraw,
      uiKit: config.tracksUIKit
        ? .init(bundle: config.uikitBundle.bundle, tracksHostingControllers: config.tracksHostingControllers)
        : nil
    )
  }

  static var crashConfig: KSCrashInstrumentationConfig {
    IntegrationTestScenario.isEnabled ? IntegrationTestScenario.crashConfig : .default
  }

  /// Session replay settings, read once at launch from the environment or launch arguments:
  /// `SESSION_REPLAY` (`on` or `off`), `SESSION_REPLAY_TEXT_MASKING` (`all`, `inputs` or `none`)
  /// `SESSION_REPLAY_IMAGES` (`placeholder` or `content`) and `SESSION_REPLAY_TOUCHES` (`on` or
  /// `off`). The eval's ablations also read `SESSION_REPLAY_ON_CHANGE`, `SESSION_REPLAY_ANIMATIONS`
  /// and `SESSION_REPLAY_SCROLL` (`on` or `off`) and `SESSION_REPLAY_MIN_INTERVAL` (seconds).
  /// Replay is on, with the instrumentation's defaults, unless they say otherwise.
  static var replayEnabled: Bool { setting("SESSION_REPLAY") != "off" }

  static var replayConfig: SessionReplayConfig {
    let defaults = SessionReplayConfig()
    func flag(_ name: String, _ fallback: Bool) -> Bool { setting(name).map { $0 == "on" } ?? fallback }
    let text = setting("SESSION_REPLAY_TEXT_MASKING").flatMap(ReplayPrivacy.TextMasking.init(rawValue:)) ?? .all
    let images = setting("SESSION_REPLAY_IMAGES").flatMap(ReplayPrivacy.ImageCapture.init(rawValue:)) ?? .placeholder
    return SessionReplayConfig(privacy: ReplayPrivacy(text: text, images: images),
                               minimumInterval: setting("SESSION_REPLAY_MIN_INTERVAL").flatMap(Double.init) ?? defaults.minimumInterval,
                               recordsTouches: flag("SESSION_REPLAY_TOUCHES", defaults.recordsTouches))
  }

  // The demo itself keeps the instrumentation default; integration launches
  // choose it with `--httpSemanticConvention`.
  static var httpSemanticConvention: HTTPSemanticConvention {
    IntegrationTestScenario.isEnabled ? IntegrationTestScenario.httpSemanticConvention : .old
  }

  /// Symbol names are on, so a hang's stack trace reads as sent: this app has no backend that
  /// symbolicates from its dSYMs. Hangs are recorded under a debugger too, so a hang triggered
  /// from an Xcode run still reports.
  static var hangConfig: AppHangInstrumentationConfiguration {
    var config = AppHangInstrumentationConfiguration()
    config.includesSymbolNames = true
    config.recordsHangsWhileTraced = true
    config.jitterBusyRate = 0.5
    config.jitterHitchTimeRatio = IntegrationTestScenario.countsHitches ? 0.05 : nil
    return config
  }
}

enum Telemetry {
  nonisolated(unsafe) private static var urlSessionInstrumentation: URLSessionInstrumentation?
  nonisolated(unsafe) private(set) static var sessionReplay: SessionReplayInstrumentation?
  nonisolated(unsafe) private(set) static var interaction: InteractionInstrumentation?
  nonisolated(unsafe) private static var metricKitInstrumentation: MetricKitInstrumentation?
  nonisolated(unsafe) private static var batchLogProcessor: LogRecordProcessor?

  /// Exports every span and log record recorded so far.
  static func forceFlush() {
    guard let batchLogProcessor else {
      OpenTelemetryAgent.forceFlush()
      return
    }
    (OpenTelemetry.instance.tracerProvider as? TracerProviderSdk)?.forceFlush()
    _ = batchLogProcessor.forceFlush(explicitTimeout: nil)
  }

  /// Whether this build starts telemetry through OpenTelemetryAgentAutoStart, from the Info.plist
  /// configuration, instead of `start()`: the eval's zero-code arm.
  static var startsAutomatically: Bool {
    (Bundle.main.object(forInfoDictionaryKey: "OpenTelemetryAutoStart") as? String)?.uppercased() == "YES"
  }

  /// The scopes of telemetry about an earlier time, which the Vitals and Screen processors would
  /// stamp with readings and the screen from now: launch spans start in the past, and a crash is
  /// reported on the next launch.
  /// Spelled out because neither instrumentation exports its scope name.
  private static let scopesAboutThePast: Set<String> = ["io.opentelemetry.lifecycle", "io.opentelemetry.kscrash"]

  /// Scopes the Vitals log processor leaves alone: the past, and replay, whose records are frequent
  /// enough that per-record readings would cost more bytes than they explain.
  private static let scopesWithoutVitals = scopesAboutThePast.union([ReplayConstants.instrumentationScope])

  @MainActor
  static func start() {
    // The eval's launcher arm: the same pipeline, from the Info.plist configuration, in one call.
    if TelemetryConfig.setting("OTEL_AGENT_ARM") == "launcher" {
      do {
        try OpenTelemetryAgent.start()
      } catch {
        print("OpenTelemetryAgent didn't start: \(error)")
      }
      return
    }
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

    let screenConfig = TelemetryConfig.screenConfig
    let spanExporter = OtlpHttpTraceExporter(endpoint: tracesEndpoint,
                                             httpClient: ExportMonitor.shared.client(for: .spans),
                                             envVarHeaders: TelemetryConfig.exporterHeaders)
    var tracerProviderBuilder = TracerProviderBuilder()
      .with(resource: resource)
      .add(spanProcessor: SessionSpanProcessor())
      .add(spanProcessor: UserSpanProcessor())
      .add(spanProcessor: ScopeSkippingSpanProcessor(VitalsSpanProcessor(), skipping: scopesAboutThePast))
    if screenConfig.stampsSpans {
      tracerProviderBuilder = tracerProviderBuilder
        .add(spanProcessor: ScopeSkippingSpanProcessor(ScreenSpanProcessor(), skipping: scopesAboutThePast))
    }
    tracerProviderBuilder = tracerProviderBuilder
      .add(spanProcessor: ScopeSkippingSpanProcessor(NetworkConnectivitySpanProcessor(), skipping: scopesAboutThePast))
    tracerProviderBuilder = tracerProviderBuilder.add(spanProcessor: BatchSpanProcessor(spanExporter: spanExporter))
    // The eval measures the SDK, so it leaves out the demo's own timeline and records every span
    // as a signpost interval, which is how SignPostIntegration reaches Instruments.
    tracerProviderBuilder = InstrumentsEvalScenario.isEnabled
      ? tracerProviderBuilder.add(spanProcessor: InstrumentsEvalScenario.signpostProcessor())
      : tracerProviderBuilder.add(spanProcessor: TimelineSpanProcessor())
    OpenTelemetry.registerTracerProvider(tracerProvider:
      tracerProviderBuilder.build()
    )

    let logExporter = OtlpHttpLogExporter(endpoint: logsEndpoint,
                                          httpClient: ExportMonitor.shared.client(for: .logs),
                                          envVarHeaders: TelemetryConfig.exporterHeaders)
    let batchLogProcessor = BatchLogRecordProcessor(logRecordExporter: logExporter)
    Self.batchLogProcessor = batchLogProcessor
    let exportLogProcessor: LogRecordProcessor = InstrumentsEvalScenario.isEnabled
      ? batchLogProcessor
      : TimelineLogRecordProcessor(nextProcessor: batchLogProcessor)
    let connectivityLogProcessor: LogRecordProcessor = ScopeSkippingLogRecordProcessor(
      NetworkConnectivityLogRecordProcessor(nextProcessor: exportLogProcessor),
      skipping: scopesAboutThePast,
      nextProcessor: exportLogProcessor
    )
    let vitalsLogProcessor = ScopeSkippingLogRecordProcessor(
      VitalsLogRecordProcessor(nextProcessor: connectivityLogProcessor),
      skipping: scopesWithoutVitals,
      nextProcessor: connectivityLogProcessor
    )
    OpenTelemetry.registerLoggerProvider(loggerProvider:
      LoggerProviderBuilder()
        .with(resource: resource)
        .with(processors: [
          SessionLogRecordProcessor(nextProcessor: UserLogRecordProcessor(nextProcessor: screenConfig.stampsLogs
            ? ScopeSkippingLogRecordProcessor(ScreenLogRecordProcessor(nextProcessor: vitalsLogProcessor),
                                              skipping: scopesAboutThePast,
                                              nextProcessor: vitalsLogProcessor)
            : vitalsLogProcessor)),
          ScreenStackLogRecordProcessor()
        ])
        .build()
    )

    SessionEventInstrumentation.install()
    NetworkChangeInstrumentation.install()

    // Installed in didFinishLaunching, before the app first becomes active, so it sees the
    // activation that ends the cold start.
    if !IntegrationTestScenario.installsAppLaunchLate {
      MincoreLaunchInstrumentation.install()
    }

    // Installed after the providers are registered, because the first screen appears right
    // after this returns. Swizzling UIViewController reports the UIKit screens; the Settings
    // tab is SwiftUI and reports itself through .otelScreen in SettingsView.
    ScreenInstrumentation.install(configuration: TelemetryConfig.screenInstrumentationConfiguration)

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
    if TelemetryConfig.replayEnabled && !IntegrationTestScenario.isEnabled
      && (!InstrumentsEvalScenario.isEnabled || InstrumentsEvalScenario.replayEnabled) {
      MainActor.assumeIsolated {
        let replay = SessionReplayInstrumentation(config: TelemetryConfig.replayConfig)
        replay.start()
        sessionReplay = replay
      }
    }

    // The click-dedup eval turns the Interaction instrumentation on beside replay.
    if TelemetryConfig.setting("INTERACTION_TAPS") == "on" || InstrumentsEvalScenario.isEnabled {
      MainActor.assumeIsolated {
        interaction = InteractionInstrumentation()
      }
    }

    // Installed from didFinishLaunching, on the main thread, so the run loop observer is in
    // place for the first hang. Hangs are reported through the TracerProvider registered above.
    AppHangInstrumentation.install(configuration: TelemetryConfig.hangConfig)

    // The demo leaves MetricKit out; the eval subscribes so the coverage matrix can say what it
    // delivers on the device it runs on.
    if InstrumentsEvalScenario.isEnabled {
      let metricKit = MetricKitInstrumentation()
      metricKit.start()
      metricKitInstrumentation = metricKit
    }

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

/// Records every OTLP export attempt for the Load Test screen, and can answer the next
/// attempts with a failure the collector never sent, to show the exporters' retries.
final class ExportMonitor: ObservableObject, @unchecked Sendable {
  static let shared = ExportMonitor()
  private static let maxAttempts = 200

  enum Signal: String {
    case logs
    case spans
  }

  enum InjectedFailure: String, CaseIterable, Identifiable {
    case unavailable = "503"
    case throttled = "429 + Retry-After"
    case badRequest = "400"

    var id: String { rawValue }

    var statusCode: Int {
      switch self {
      case .unavailable: return 503
      case .throttled: return 429
      case .badRequest: return 400
      }
    }

    var headerFields: [String: String] {
      self == .throttled ? ["Retry-After": "2"] : [:]
    }
  }

  struct Attempt: Identifiable {
    let id = UUID()
    let signal: Signal
    let startedAt: Date
    let sincePreviousAttempt: TimeInterval?
    let statusCode: Int?
    let injected: Bool
    let error: String?

    var succeeded: Bool { statusCode.map { (200 ..< 300).contains($0) } ?? false }
  }

  @Published private(set) var attempts: [Attempt] = []

  private let lock = NSLock()
  private var injections: [Signal: (failure: InjectedFailure, remaining: Int)] = [:]
  private var previousAttemptStart: [Signal: Date] = [:]

  func client(for signal: Signal) -> HTTPClient {
    MonitoredHTTPClient(signal: signal, monitor: self)
  }

  /// Answers the next `count` export attempts of each signal with `failure`.
  func inject(_ failure: InjectedFailure, count: Int) {
    lock.lock()
    injections = [.logs: (failure, count), .spans: (failure, count)]
    lock.unlock()
  }

  func clear() {
    lock.lock()
    previousAttemptStart = [:]
    lock.unlock()
    attempts = []
  }

  fileprivate func beginAttempt(_ signal: Signal) -> (startedAt: Date, sincePrevious: TimeInterval?, injected: InjectedFailure?) {
    let now = Date()
    lock.lock()
    defer { lock.unlock() }
    let sincePrevious = previousAttemptStart[signal].map { now.timeIntervalSince($0) }
    previousAttemptStart[signal] = now
    guard let injection = injections[signal], injection.remaining > 0 else {
      return (now, sincePrevious, nil)
    }
    injections[signal] = (injection.failure, injection.remaining - 1)
    return (now, sincePrevious, injection.failure)
  }

  fileprivate func record(_ attempt: Attempt) {
    DispatchQueue.main.async {
      self.attempts.append(attempt)
      self.attempts.removeFirst(max(0, self.attempts.count - Self.maxAttempts))
    }
  }
}

/// Sends through `BaseHTTPClient` unless the monitor injects a failure, and records the outcome.
private struct MonitoredHTTPClient: HTTPClient {
  let signal: ExportMonitor.Signal
  let monitor: ExportMonitor
  let wrapped = BaseHTTPClient()

  func send(request: URLRequest, completion: @escaping (Result<HTTPURLResponse, Error>) -> Void) {
    let (startedAt, sincePrevious, injected) = monitor.beginAttempt(signal)
    if let injected, let url = request.url,
       let response = HTTPURLResponse(url: url, statusCode: injected.statusCode, httpVersion: "HTTP/1.1", headerFields: injected.headerFields) {
      monitor.record(.init(signal: signal, startedAt: startedAt, sincePreviousAttempt: sincePrevious,
                           statusCode: injected.statusCode, injected: true, error: nil))
      completion(.success(response))
      return
    }
    wrapped.send(request: request) { [signal, monitor] result in
      let statusCode: Int?
      let error: String?
      switch result {
      case let .success(response):
        statusCode = response.statusCode
        error = nil
      case let .failure(failure as URLError):
        statusCode = nil
        error = "URLError \(failure.code.rawValue)"
      case let .failure(failure):
        let description = String(describing: failure)
        statusCode = description.split(separator: " ").last.flatMap { Int($0) }
        error = statusCode == nil ? description : nil
      }
      monitor.record(.init(signal: signal, startedAt: startedAt, sincePreviousAttempt: sincePrevious,
                           statusCode: statusCode, injected: false, error: error))
      completion(result)
    }
  }

  func send(request: URLRequest) async throws -> HTTPURLResponse {
    try await wrapped.send(request: request)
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

// Screen settings edited from the Settings tab. Read once at startup by
// TelemetryConfig.screenInstrumentationConfiguration.
enum ScreenConfigStore {
  private static let key = "HackerNewsDemo.screen.config"

  /// Which bundle's view controllers the UIKit front end reports.
  enum UIKitBundle: String, Codable, CaseIterable {
    case main
    case uikit

    var bundle: Bundle {
      switch self {
      case .main: .main
      case .uikit: Bundle(for: UIViewController.self)
      }
    }

    var label: String {
      switch self {
      case .main: "App"
      case .uikit: "UIKit"
      }
    }
  }

  struct Values: Codable, Equatable {
    var recordsNavigation = true
    var recordsTimeToFirstDraw = true
    var tracksUIKit = true
    var uikitBundle = UIKitBundle.main
    var tracksHostingControllers = false
    var stampsSpans = true
    var stampsLogs = true

    init() {}

    // Decodes field by field so a value saved before a field existed keeps its default.
    init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      let defaults = Values()
      recordsNavigation = try container.decodeIfPresent(Bool.self, forKey: .recordsNavigation) ?? defaults.recordsNavigation
      recordsTimeToFirstDraw = try container.decodeIfPresent(Bool.self, forKey: .recordsTimeToFirstDraw) ?? defaults.recordsTimeToFirstDraw
      tracksUIKit = try container.decodeIfPresent(Bool.self, forKey: .tracksUIKit) ?? defaults.tracksUIKit
      uikitBundle = try container.decodeIfPresent(UIKitBundle.self, forKey: .uikitBundle) ?? defaults.uikitBundle
      tracksHostingControllers = try container.decodeIfPresent(Bool.self, forKey: .tracksHostingControllers) ?? defaults.tracksHostingControllers
      stampsSpans = try container.decodeIfPresent(Bool.self, forKey: .stampsSpans) ?? defaults.stampsSpans
      stampsLogs = try container.decodeIfPresent(Bool.self, forKey: .stampsLogs) ?? defaults.stampsLogs
    }
  }

  static func load() -> Values {
    guard let data = UserDefaults.standard.data(forKey: key),
          let values = try? JSONDecoder().decode(Values.self, from: data) else {
      return Values()
    }
    return values
  }

  static func save(_ values: Values) {
    UserDefaults.standard.set(try? JSONEncoder().encode(values), forKey: key)
  }
}
