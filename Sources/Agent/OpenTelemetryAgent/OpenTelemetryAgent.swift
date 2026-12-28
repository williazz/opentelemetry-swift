/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AppHang
import Crash
import Foundation
import MincoreLaunchInstrumentation
import OpenTelemetryApi
import OpenTelemetryProtocolExporterCommon
import OpenTelemetryProtocolExporterHttp
import OpenTelemetrySdk
import ResourceExtension
import ScreenInstrumentation
import SessionReplay
import Sessions
import SignPostIntegration
import StdoutExporter
import URLSessionInstrumentation
import Users
import Vitals
#if canImport(CoreData) && canImport(ObjectiveC)
  import CoreDataInstrumentation
#endif
#if canImport(CoreML) && canImport(ObjectiveC)
  import CoreMLInstrumentation
#endif
#if canImport(AVFAudio) && !os(macOS)
  import AudioSessionInstrumentation
#endif
#if canImport(MetricKit) && !os(tvOS) && !os(macOS)
  import MetricKitInstrumentation
#endif
#if !os(watchOS)
  import NetworkStatus
#endif
#if os(iOS)
  import InteractionInstrumentation
#endif

/// What `OpenTelemetryAgent.start(_:)` set up.
public struct AgentStartReport: Sendable, Equatable, CustomStringConvertible {
  public enum Outcome: Sendable, Equatable, CustomStringConvertible {
    /// The agent set it up.
    case installed
    /// The app had already set it up, so the agent left it alone.
    case installedByHost
    /// The configuration turned it off.
    case disabled
    /// It doesn't run here, for the reason given.
    case unavailable(String)

    public var description: String {
      switch self {
      case .installed: return "installed"
      case .installedByHost: return "installed by host"
      case .disabled: return "disabled"
      case let .unavailable(reason): return "unavailable (\(reason))"
      }
    }
  }

  /// `traces`, `metrics` and `logs`.
  public internal(set) var providers: [String: Outcome] = [:]
  /// Keyed by section name, such as `app_hang`.
  public internal(set) var instrumentations: [String: Outcome] = [:]

  public var description: String {
    let providers = self.providers.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
    let instrumentations = self.instrumentations.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
    return "providers: \(providers.joined(separator: ", ")); instrumentations: \(instrumentations.joined(separator: ", "))"
  }
}

/// Sets up OpenTelemetry for an app in one call: the resource, the tracer, meter and logger
/// providers with their processors and exporters, and every instrumentation this package ships,
/// each on unless the configuration turns it off.
///
/// ```swift
/// import OpenTelemetryAgent
///
/// func application(_ application: UIApplication,
///                  didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
///   try? OpenTelemetryAgent.start()
///   return true
/// }
/// ```
///
/// Call it from `application(_:didFinishLaunchingWithOptions:)`, before the first screen
/// appears and before the app first becomes active, so launch, screen and hang instrumentation
/// see them. The `OpenTelemetryAgentAutoStart` product calls it at that moment without code.
public enum OpenTelemetryAgent {
  private static let lock = NSLock()
  nonisolated(unsafe) private static var _report: AgentStartReport?
  nonisolated(unsafe) private static var flushLogs: LogRecordProcessor?
  nonisolated(unsafe) private static var flushMetrics: MeterProviderSdk?

  private static var report: AgentStartReport? {
    get { lock.withLock { _report } }
    set { lock.withLock { _report = newValue } }
  }

  /// The report of the call that started the agent, or nil before one.
  public static var startReport: AgentStartReport? { report }

  /// Exports what the providers the agent set up hold now, waiting up to `timeout` seconds for
  /// each. Providers the app set up itself are left to the app.
  /// Callable from any thread.
  public static func forceFlush(timeout: TimeInterval = 5) {
    guard let report else { return }
    if report.providers["traces"] == .installed {
      (OpenTelemetry.instance.tracerProvider as? TracerProviderSdk)?.forceFlush(timeout: timeout)
    }
    let (logs, metrics) = lock.withLock { (flushLogs, flushMetrics) }
    _ = logs?.forceFlush(explicitTimeout: timeout)
    _ = metrics?.forceFlush()
  }

  static func keepForFlush(logs: LogRecordProcessor? = nil, metrics: MeterProviderSdk? = nil) {
    lock.withLock {
      if let logs { flushLogs = logs }
      if let metrics { flushMetrics = metrics }
    }
  }

  /// Starts the agent with `AgentConfiguration.load()`.
  @MainActor @discardableResult
  public static func start() throws -> AgentStartReport {
    if let report { return report }
    return try start(AgentConfiguration.load())
  }

  /// Starts the agent with `configuration`.
  ///
  /// Only the first call takes effect; later calls return its report. An instrumentation or
  /// provider the app set up itself is left alone and reported as `installedByHost`, and the
  /// app's own install calls keep working as before. If the configuration is invalid this throws
  /// before setting anything up.
  @MainActor @discardableResult
  public static func start(_ configuration: AgentConfiguration) throws -> AgentStartReport {
    try start(configuration, didFinishLaunchingAt: nil)
  }

  /// Starts from inside the app's `didFinishLaunching` notification, as auto-start does:
  /// `didFinishLaunchingAt` is when it was posted, which launch instrumentation can no longer observe.
  @MainActor @discardableResult
  package static func start(_ configuration: AgentConfiguration, didFinishLaunchingAt: Date?) throws -> AgentStartReport {
    if let report { return report }
    let plan = try AgentPlan(configuration, didFinishLaunchingAt: didFinishLaunchingAt)
    if configuration.logsDebugMessages { OpenTelemetry.setDebugEnabled(true) }
    let report = configuration.disabled ? AgentPlan.disabledReport() : plan.run()
    self.report = report
    InternalLogger.info("OpenTelemetryAgent started: \(report)")
    return report
  }
}

/// Everything the agent will set up, built and checked before any of it happens.
@MainActor
struct AgentPlan {
  let configuration: AgentConfiguration
  let didFinishLaunchingAt: Date?
  let instrumentation: InstrumentationConfiguration
  let appHang: AppHangInstrumentationConfiguration?
  let appLaunch: AppLaunchInstrumentationConfiguration?
  let vitals: VitalsConfig?
  let screen: ScreenInstrumentationConfiguration?
  let sessions: SessionConfig?
  #if CrashReporting
    let crash: KSCrashInstrumentationConfig?
  #else
    let crash: Bool?
  #endif
  let urlSession: URLSessionOptions?
  let sessionReplay: SessionReplayConfig?
  let metricKitUsesAppleStacktraceFormat: Bool?
  #if os(iOS)
    let interaction: InteractionConfiguration?
  #endif
  #if !os(watchOS)
    let network: NetworkChangeConfig?
  #endif

  /// The scopes of telemetry about an earlier time, which per-record readings of now would
  /// mislabel: launch spans start in the past, and a crash is reported on the next launch.
  static let scopesAboutThePast: Set<String> = ["io.opentelemetry.lifecycle", "io.opentelemetry.kscrash"]
  /// Replay records come often enough that per-record readings cost more than they explain.
  static let scopesWithoutVitals = scopesAboutThePast.union([ReplayConstants.instrumentationScope])

  init(_ configuration: AgentConfiguration, didFinishLaunchingAt: Date? = nil) throws {
    self.configuration = configuration
    self.didFinishLaunchingAt = didFinishLaunchingAt
    let sections = configuration.instrumentation
    instrumentation = sections
    func build<Options, Result>(_ section: InstrumentationSection<Options>,
                                _ make: (InstrumentationSection<Options>) throws -> Result) throws -> Result? {
      sections.isEnabled(section) ? try make(section) : nil
    }
    appHang = try build(sections.appHang, InstrumentationOptions.appHang)
    appLaunch = try build(sections.appLaunch, InstrumentationOptions.appLaunch)
    vitals = try build(sections.vitals, InstrumentationOptions.vitals)
    screen = try build(sections.screen, InstrumentationOptions.screen)
    sessions = try build(sections.sessions, InstrumentationOptions.sessions)
    crash = try build(sections.crash, InstrumentationOptions.crash)
    urlSession = try build(sections.urlSession, InstrumentationOptions.urlSession)
    sessionReplay = try build(sections.sessionReplay, InstrumentationOptions.sessionReplay)
    metricKitUsesAppleStacktraceFormat = try build(sections.metricKit, InstrumentationOptions.metricKit)
    #if os(iOS)
      interaction = try build(sections.interaction, InstrumentationOptions.interaction)
    #endif
    #if !os(watchOS)
      network = try build(sections.network, InstrumentationOptions.network)
    #endif
    for (key, section) in [("signpost", sections.signpost), ("core_data", sections.coreData),
                           ("audio_session", sections.audioSession), ("core_ml", sections.coreML), ("users", sections.users)] {
      InstrumentationOptions.none(key, section)
    }
  }

  static func disabledReport() -> AgentStartReport {
    var report = AgentStartReport()
    for signal in ["traces", "metrics", "logs"] { report.providers[signal] = .disabled }
    for key in AgentInstrumentationKey.all { report.instrumentations[key] = .disabled }
    return report
  }

  static func exporterURLs(_ configuration: AgentConfiguration) -> [URL] {
    let exporters = (configuration.tracerProvider?.processors ?? []).map(\.exporter)
      + (configuration.loggerProvider?.processors ?? []).map(\.exporter)
      + (configuration.meterProvider?.readers ?? []).map(\.exporter)
    return exporters.compactMap {
      if case let .otlpHTTP(otlp) = $0 { return otlp.endpoint }
      return nil
    }
  }

  func isOn<Options>(_ section: InstrumentationSection<Options>) -> Bool {
    instrumentation.isEnabled(section)
  }

  // MARK: Run

  func run() -> AgentStartReport {
    var report = AgentStartReport()
    let resource = makeResource()

    // Before the providers: the span and log processors read the managers they find.
    if let sessions {
      report.instrumentations["sessions"] = SessionManagerProvider.hasInstance ? .installedByHost : {
        SessionManagerProvider.register(sessionManager: SessionManager(configuration: sessions))
        return .installed
      }()
    } else {
      report.instrumentations["sessions"] = .disabled
    }

    registerPropagators()
    report.providers["metrics"] = registerMeterProvider(resource: resource)

    // After the meter provider, which memory metrics register with, and before the tracer and
    // logger providers, because CPU is measured from when the manager is created.
    if let vitals {
      if VitalsManagerProvider.hasInstance {
        report.instrumentations["vitals"] = .installedByHost
        MemoryMetrics.registerIfReady()
      } else {
        VitalsManagerProvider.register(vitalsManager: VitalsManager(configuration: vitals))
        report.instrumentations["vitals"] = .installed
      }
    } else {
      report.instrumentations["vitals"] = .disabled
    }

    report.providers["traces"] = registerTracerProvider(resource: resource)
    report.providers["logs"] = registerLoggerProvider(resource: resource)
    // Both live in the tracer provider's processors, so a host's provider decides them.
    let tracesByHost = report.providers["traces"] == .installedByHost
    report.instrumentations["users"] = isOn(instrumentation.users) ? (tracesByHost ? .installedByHost : .installed) : .disabled
    report.instrumentations["signpost"] = isOn(instrumentation.signpost) ? (tracesByHost ? .installedByHost : .installed) : .disabled

    installInstrumentations(into: &report)
    return report
  }

  func makeResource() -> Resource {
    var resource = DefaultResources().get()
    resource.merge(other: Resource(attributes: configuration.resourceAttributes))
    return resource
  }

  func registerPropagators() {
    let textPropagators: [TextMapPropagator] = configuration.propagators.compactMap {
      switch $0 {
      case .traceContext: return W3CTraceContextPropagator()
      case .b3: return B3Propagator(true)
      case .b3multi: return B3Propagator(false)
      case .jaeger: return JaegerPropagator()
      case .baggage: return nil
      }
    }
    let baggagePropagator: TextMapBaggagePropagator = W3CBaggagePropagator()
    OpenTelemetry.registerPropagators(textPropagators: textPropagators, baggagePropagator: baggagePropagator)
  }

  // MARK: Providers

  func registerTracerProvider(resource: Resource) -> AgentStartReport.Outcome {
    guard OpenTelemetry.instance.tracerProvider is DefaultTracerProvider else { return .installedByHost }
    guard let tracerProvider = configuration.tracerProvider else { return .disabled }
    var builder = TracerProviderBuilder()
      .with(resource: resource)
      .with(sampler: Self.sampler(tracerProvider.sampler))
      .with(spanLimits: spanLimits())
    if sessions != nil { builder = builder.add(spanProcessor: SessionSpanProcessor()) }
    if isOn(instrumentation.users) { builder = builder.add(spanProcessor: UserSpanProcessor()) }
    if vitals != nil {
      builder = builder.add(spanProcessor: ScopeSkippingSpanProcessor(VitalsSpanProcessor(), skipping: Self.scopesAboutThePast))
    }
    if screen != nil {
      builder = builder.add(spanProcessor: ScopeSkippingSpanProcessor(ScreenSpanProcessor(), skipping: Self.scopesAboutThePast))
    }
    #if !os(watchOS)
      if network != nil {
        builder = builder.add(spanProcessor: ScopeSkippingSpanProcessor(NetworkConnectivitySpanProcessor(),
                                                                        skipping: Self.scopesAboutThePast))
      }
    #endif
    for processor in tracerProvider.processors {
      builder = builder.add(spanProcessor: Self.spanProcessor(processor))
    }
    if isOn(instrumentation.signpost) {
      builder = builder.add(spanProcessor: OSSignposterIntegration())
    }
    OpenTelemetry.registerTracerProvider(tracerProvider: builder.build())
    return .installed
  }

  func registerLoggerProvider(resource: Resource) -> AgentStartReport.Outcome {
    guard OpenTelemetry.instance.loggerProvider is DefaultLoggerProvider else { return .installedByHost }
    guard let loggerProvider = configuration.loggerProvider else { return .disabled }
    let logLimits = self.logLimits()
    let processors = loggerProvider.processors.map(Self.logRecordProcessor)
    let exporting: LogRecordProcessor = processors.count == 1 ? processors[0] : MultiLogRecordProcessor(logRecordProcessors: processors)
    OpenTelemetryAgent.keepForFlush(logs: exporting)
    // Innermost first: connectivity, then vitals, then screen, user and session, as the eval app
    // chains them by hand.
    var chain = exporting
    #if !os(watchOS)
      if network != nil {
        chain = ScopeSkippingLogRecordProcessor(NetworkConnectivityLogRecordProcessor(nextProcessor: chain),
                                               skipping: Self.scopesAboutThePast, nextProcessor: chain)
      }
    #endif
    if vitals != nil {
      chain = ScopeSkippingLogRecordProcessor(VitalsLogRecordProcessor(nextProcessor: chain, logLimits: logLimits),
                                             skipping: Self.scopesWithoutVitals, nextProcessor: chain)
    }
    if screen != nil {
      chain = ScopeSkippingLogRecordProcessor(ScreenLogRecordProcessor(nextProcessor: chain),
                                             skipping: Self.scopesAboutThePast, nextProcessor: chain)
    }
    if isOn(instrumentation.users) { chain = UserLogRecordProcessor(nextProcessor: chain, logLimits: logLimits) }
    if sessions != nil { chain = SessionLogRecordProcessor(nextProcessor: chain) }
    OpenTelemetry.registerLoggerProvider(loggerProvider: LoggerProviderBuilder()
      .with(resource: resource)
      .with(logLimits: logLimits)
      .with(processors: [chain])
      .build())
    return .installed
  }

  func registerMeterProvider(resource: Resource) -> AgentStartReport.Outcome {
    guard OpenTelemetry.instance.meterProvider is DefaultMeterProvider else { return .installedByHost }
    guard let meterProvider = configuration.meterProvider else { return .disabled }
    let readers = meterProvider.readers.map { reader in
      PeriodicMetricReaderBuilder(exporter: Self.metricExporter(reader.exporter))
        .setInterval(timeInterval: reader.interval)
        .setExportTimeout(timeInterval: reader.timeout)
        .build()
    }
    // A provider without a reader would record what nobody collects.
    guard let first = readers.first else { return .disabled }
    // The SDK aggregates only instruments a view selects, so every instrument gets the default view.
    var builder = MeterProviderSdk.builder().setResource(resource: resource).registerMetricReader(reader: first)
      .registerView(selector: InstrumentSelector.builder().setInstrument(name: ".*").build(), view: View.builder().build())
    for reader in readers.dropFirst() {
      builder = builder.registerMetricReader(reader: reader)
    }
    let provider = builder.build()
    OpenTelemetryAgent.keepForFlush(metrics: provider)
    OpenTelemetry.registerMeterProvider(meterProvider: provider)
    return .installed
  }

  func spanLimits() -> SpanLimits {
    var limits = SpanLimits()
    if let count = configuration.attributeLimits.attributeCountLimit {
      limits = limits.settingAttributeCountLimit(UInt(count))
    }
    if let length = configuration.attributeLimits.attributeValueLengthLimit {
      limits = limits.settingAttributeValueLengthLimit(UInt(length))
    }
    return limits
  }

  func logLimits() -> LogLimits {
    let defaults = LogLimits()
    return LogLimits(maxAttributeCount: configuration.attributeLimits.attributeCountLimit ?? defaults.maxAttributeCount,
                     maxAttributeLength: configuration.attributeLimits.attributeValueLengthLimit ?? defaults.maxAttributeLength)
  }

  static func sampler(_ configuration: SamplerConfiguration) -> Sampler {
    switch configuration {
    case .alwaysOn: return Samplers.alwaysOn
    case .alwaysOff: return Samplers.alwaysOff
    case let .traceIDRatioBased(ratio): return Samplers.traceIdRatio(ratio: ratio)
    case let .parentBased(root): return Samplers.parentBased(root: sampler(root))
    }
  }

  static func otlpConfiguration(_ exporter: OTLPHTTPExporterConfiguration) -> OtlpConfiguration {
    let compression: CompressionType = switch exporter.compression {
    case .gzip: .gzip
    case .deflate: .deflate
    case .none: .none
    }
    return OtlpConfiguration(timeout: exporter.timeout,
                             compression: compression,
                             headers: exporter.headers.isEmpty ? nil : exporter.headers,
                             exportAsJson: exporter.encoding == .json)
  }

  static func spanProcessor(_ processor: ProcessorConfiguration) -> SpanProcessor {
    func exporter(_ configuration: ExporterConfiguration) -> SpanExporter {
      switch configuration {
      case let .otlpHTTP(otlp):
        return OtlpHttpTraceExporter(endpoint: otlp.endpoint, config: otlpConfiguration(otlp), envVarHeaders: nil)
      case .console:
        return StdoutSpanExporter()
      }
    }
    switch processor {
    case let .batch(batch):
      return BatchSpanProcessor(spanExporter: exporter(batch.exporter), scheduleDelay: batch.scheduleDelay,
                                exportTimeout: batch.exportTimeout, maxQueueSize: batch.maxQueueSize,
                                maxExportBatchSize: batch.maxExportBatchSize)
    case let .simple(configuration):
      return SimpleSpanProcessor(spanExporter: exporter(configuration))
    }
  }

  static func logRecordProcessor(_ processor: ProcessorConfiguration) -> LogRecordProcessor {
    func exporter(_ configuration: ExporterConfiguration) -> LogRecordExporter {
      switch configuration {
      case let .otlpHTTP(otlp):
        return OtlpHttpLogExporter(endpoint: otlp.endpoint, config: otlpConfiguration(otlp), envVarHeaders: nil)
      case .console:
        return StdoutLogExporter()
      }
    }
    switch processor {
    case let .batch(batch):
      return BatchLogRecordProcessor(logRecordExporter: exporter(batch.exporter), scheduleDelay: batch.scheduleDelay,
                                     exportTimeout: batch.exportTimeout, maxQueueSize: batch.maxQueueSize,
                                     maxExportBatchSize: batch.maxExportBatchSize)
    case let .simple(configuration):
      return SimpleLogRecordProcessor(logRecordExporter: exporter(configuration))
    }
  }

  static func metricExporter(_ configuration: ExporterConfiguration) -> MetricExporter {
    switch configuration {
    case let .otlpHTTP(otlp):
      return OtlpHttpMetricExporter(endpoint: otlp.endpoint, config: otlpConfiguration(otlp), envVarHeaders: nil)
    case .console:
      return StdoutMetricExporter(isDebug: false)
    }
  }

  // MARK: Instrumentations

  /// In the order the HackerNewsDemo installs them by hand: session events, then launch before
  /// the first activation, screens before the first screen, crashes once sessions and logs are
  /// in place, then network, replay, taps and hangs, then the rest.
  func installInstrumentations(into report: inout AgentStartReport) {
    func install(_ key: String, enabled: Bool, alreadyInstalled: Bool, _ body: () -> Void) {
      guard enabled else {
        report.instrumentations[key] = .disabled
        return
      }
      if alreadyInstalled {
        report.instrumentations[key] = .installedByHost
        return
      }
      body()
      report.instrumentations[key] = .installed
    }
    func unavailable(_ key: String, enabled: Bool, _ reason: String) {
      report.instrumentations[key] = enabled ? .unavailable(reason) : .disabled
    }

    if sessions != nil {
      // The manager may be the host's, but session events are the agent's to install if missing.
      if !SessionEventInstrumentation.isInstalled { SessionEventInstrumentation.install() }
    }

    install("app_launch", enabled: appLaunch != nil, alreadyInstalled: MincoreLaunchInstrumentation.isInstalled) {
      MincoreLaunchInstrumentation.install(configuration: appLaunch!, didFinishLaunchingAt: didFinishLaunchingAt)
    }

    #if canImport(UIKit) && !os(watchOS)
      install("screen", enabled: screen != nil, alreadyInstalled: ScreenInstrumentation.hasInstalled) {
        ScreenInstrumentation.install(configuration: screen!)
      }
    #else
      unavailable("screen", enabled: screen != nil, "needs UIKit")
    #endif

    #if CrashReporting
      install("crash", enabled: crash != nil, alreadyInstalled: KSCrashInstrumentation.isInstalled) {
        KSCrashInstrumentation.install(config: crash!)
      }
    #else
      unavailable("crash", enabled: crash != nil, "the package's CrashReporting trait is off")
    #endif

    #if !os(watchOS)
      install("network", enabled: network != nil, alreadyInstalled: NetworkChangeInstrumentation.hasInstalled) {
        NetworkChangeInstrumentation.install(configuration: network!)
      }
    #else
      report.instrumentations["network"] = .unavailable("not on watchOS")
    #endif

    install("url_session", enabled: urlSession != nil, alreadyInstalled: URLSessionInstrumentation.hasInstalled) {
      AgentInstances.urlSession = URLSessionInstrumentation(configuration: InstrumentationOptions.finishURLSession(
        urlSession!, instrumentation.urlSession, excludedURLs: Set(Self.exporterURLs(configuration))
      ))
    }

    #if os(iOS)
      install("session_replay", enabled: sessionReplay != nil, alreadyInstalled: SessionReplayInstrumentation.isAnyRunning) {
        let replay = SessionReplayInstrumentation(config: sessionReplay!)
        replay.start()
        AgentInstances.sessionReplay = replay
      }
    #else
      unavailable("session_replay", enabled: sessionReplay != nil, "iOS only")
    #endif

    #if os(iOS)
      install("interaction", enabled: interaction != nil, alreadyInstalled: InteractionInstrumentation.isRecording) {
        AgentInstances.interaction = InteractionInstrumentation(configuration: interaction!)
      }
    #else
      report.instrumentations["interaction"] = .unavailable("iOS only")
    #endif

    install("app_hang", enabled: appHang != nil, alreadyInstalled: AppHangInstrumentation.isInstalled) {
      AppHangInstrumentation.install(configuration: appHang!)
    }

    #if canImport(MetricKit) && !os(tvOS) && !os(macOS)
      install("metric_kit", enabled: metricKitUsesAppleStacktraceFormat != nil,
              alreadyInstalled: MetricKitInstrumentation.isAnyStarted) {
        let metricKit = MetricKitInstrumentation(configuration: MetricKitConfiguration(
          useAppleStacktraceFormat: metricKitUsesAppleStacktraceFormat!
        ))
        metricKit.start()
        AgentInstances.metricKit = metricKit
      }
    #else
      unavailable("metric_kit", enabled: metricKitUsesAppleStacktraceFormat != nil, "MetricKit isn't on this platform")
    #endif

    #if canImport(CoreData) && canImport(ObjectiveC)
      install("core_data", enabled: isOn(instrumentation.coreData), alreadyInstalled: CoreDataInstrumentation.hasInstalled) {
        CoreDataInstrumentation.install()
      }
    #else
      unavailable("core_data", enabled: isOn(instrumentation.coreData), "Core Data isn't on this platform")
    #endif

    #if canImport(AVFAudio) && !os(macOS)
      install("audio_session", enabled: isOn(instrumentation.audioSession),
              alreadyInstalled: AudioSessionInstrumentation.hasInstalled) {
        AudioSessionInstrumentation.install()
      }
    #else
      unavailable("audio_session", enabled: isOn(instrumentation.audioSession), "AVAudioSession isn't on this platform")
    #endif

    #if canImport(CoreML) && canImport(ObjectiveC)
      install("core_ml", enabled: isOn(instrumentation.coreML), alreadyInstalled: CoreMLInstrumentation.hasInstalled) {
        CoreMLInstrumentation.install()
      }
    #else
      unavailable("core_ml", enabled: isOn(instrumentation.coreML), "Core ML isn't on this platform")
    #endif
  }
}

/// The instances the agent created, kept alive for the life of the process.
@MainActor
enum AgentInstances {
  static var urlSession: URLSessionInstrumentation?
  #if os(iOS)
    static var sessionReplay: SessionReplayInstrumentation?
  #endif
  #if os(iOS)
    static var interaction: InteractionInstrumentation?
  #endif
  #if canImport(MetricKit) && !os(tvOS) && !os(macOS)
    static var metricKit: MetricKitInstrumentation?
  #endif
}

extension ProcessorConfiguration {
  var exporter: ExporterConfiguration {
    switch self {
    case let .batch(batch): return batch.exporter
    case let .simple(exporter): return exporter
    }
  }
}
