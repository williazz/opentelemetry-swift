/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import AppHang
import Crash
import Foundation
import MincoreLaunchInstrumentation
import OpenTelemetryApi
import ScreenInstrumentation
import SessionReplay
import Sessions
import URLSessionInstrumentation
import Vitals
#if !os(watchOS)
  import NetworkStatus
#endif
#if os(iOS)
  import InteractionInstrumentation
#endif

/// Everything `OpenTelemetryAgent.start(_:)` sets up: the resource, the providers with their
/// processors and exporters, and each instrumentation.
///
/// The model mirrors the OpenTelemetry declarative configuration schema (`file_format` 1.x): a
/// document read by `load()` uses the schema's keys, and each property here names the key it
/// comes from. A provider that is `nil` is not set up, as an omitted provider is in the schema.
public struct AgentConfiguration {
  /// `disabled`: when true, the agent sets up nothing.
  public var disabled: Bool

  /// `log_level` at `info` or below: turns on the SDK's internal debug logging, as
  /// `OpenTelemetry.setDebugEnabled(true)` does. Otherwise the SDK logs only its errors.
  public var logsDebugMessages: Bool = false

  /// `resource.attributes` and `resource.attributes_list`, merged over the SDK's default
  /// resource (device, OS and app attributes).
  public var resourceAttributes: [String: AttributeValue]

  /// `resource.schema_url`.
  public var resourceSchemaURL: String?

  /// `propagator.composite` and `propagator.composite_list`.
  public var propagators: [Propagator]

  /// `tracer_provider`.
  public var tracerProvider: TracerProviderConfiguration?

  /// `meter_provider`.
  public var meterProvider: MeterProviderConfiguration?

  /// `logger_provider`.
  public var loggerProvider: LoggerProviderConfiguration?

  /// `attribute_limits`.
  public var attributeLimits: AttributeLimits

  /// `instrumentation/development`.
  public var instrumentation: InstrumentationConfiguration

  /// A configuration that sets up no provider and every instrumentation with its defaults.
  public init(disabled: Bool = false,
              resourceAttributes: [String: AttributeValue] = [:],
              resourceSchemaURL: String? = nil,
              propagators: [Propagator] = [.traceContext, .baggage],
              tracerProvider: TracerProviderConfiguration? = nil,
              meterProvider: MeterProviderConfiguration? = nil,
              loggerProvider: LoggerProviderConfiguration? = nil,
              attributeLimits: AttributeLimits = AttributeLimits(),
              instrumentation: InstrumentationConfiguration = InstrumentationConfiguration()) {
    self.disabled = disabled
    self.resourceAttributes = resourceAttributes
    self.resourceSchemaURL = resourceSchemaURL
    self.propagators = propagators
    self.tracerProvider = tracerProvider
    self.meterProvider = meterProvider
    self.loggerProvider = loggerProvider
    self.attributeLimits = attributeLimits
    self.instrumentation = instrumentation
  }

  /// Exports all three signals over OTLP/HTTP to `endpoint`, the base URL that
  /// `OTEL_EXPORTER_OTLP_ENDPOINT` names: `/v1/traces`, `/v1/metrics` and `/v1/logs` are appended.
  public static func otlp(endpoint: URL,
                          headers: [(String, String)] = [],
                          serviceName: String? = nil) -> AgentConfiguration {
    func exporter(_ path: String) -> ExporterConfiguration {
      .otlpHTTP(OTLPHTTPExporterConfiguration(endpoint: endpoint.appendingPathComponent(path), headers: headers))
    }
    var configuration = AgentConfiguration(
      tracerProvider: TracerProviderConfiguration(processors: [.batch(BatchProcessorConfiguration(exporter: exporter("v1/traces")))]),
      meterProvider: MeterProviderConfiguration(readers: [PeriodicReaderConfiguration(exporter: exporter("v1/metrics"))]),
      loggerProvider: LoggerProviderConfiguration(processors: [.batch(BatchProcessorConfiguration(exporter: exporter("v1/logs")))])
    )
    if let serviceName {
      configuration.resourceAttributes["service.name"] = .string(serviceName)
    }
    return configuration
  }
}

/// A `propagator.composite` entry.
public enum Propagator: String, Sendable, CaseIterable {
  case traceContext = "tracecontext"
  case baggage
  case b3
  case b3multi
  case jaeger
}

/// `tracer_provider`.
public struct TracerProviderConfiguration {
  /// `sampler`.
  public var sampler: SamplerConfiguration
  /// `processors`.
  public var processors: [ProcessorConfiguration]

  public init(sampler: SamplerConfiguration = .parentBased(root: .alwaysOn),
              processors: [ProcessorConfiguration] = []) {
    self.sampler = sampler
    self.processors = processors
  }
}

/// `logger_provider`.
public struct LoggerProviderConfiguration {
  /// `processors`.
  public var processors: [ProcessorConfiguration]

  public init(processors: [ProcessorConfiguration] = []) {
    self.processors = processors
  }
}

/// `meter_provider`.
public struct MeterProviderConfiguration {
  /// `readers`; only `periodic` readers are supported.
  public var readers: [PeriodicReaderConfiguration]

  public init(readers: [PeriodicReaderConfiguration] = []) {
    self.readers = readers
  }
}

/// `tracer_provider.sampler`.
public indirect enum SamplerConfiguration: Equatable, Sendable {
  /// `always_on`.
  case alwaysOn
  /// `always_off`.
  case alwaysOff
  /// `trace_id_ratio_based.ratio`.
  case traceIDRatioBased(Double)
  /// `parent_based.root`; a sampled parent keeps a span, an unsampled one drops it.
  case parentBased(root: SamplerConfiguration)
}

/// A `processors` entry.
public enum ProcessorConfiguration {
  /// `batch`.
  case batch(BatchProcessorConfiguration)
  /// `simple.exporter`.
  case simple(ExporterConfiguration)
}

/// `batch`. The file gives times in milliseconds, as the schema does; here they are seconds.
/// An omitted value takes the SDK processor's own default.
public struct BatchProcessorConfiguration {
  /// `schedule_delay`.
  public var scheduleDelay: TimeInterval
  /// `export_timeout`.
  public var exportTimeout: TimeInterval
  /// `max_queue_size`.
  public var maxQueueSize: Int
  /// `max_export_batch_size`.
  public var maxExportBatchSize: Int
  /// `exporter`.
  public var exporter: ExporterConfiguration

  public init(scheduleDelay: TimeInterval = 5,
              exportTimeout: TimeInterval = 30,
              maxQueueSize: Int = 2048,
              maxExportBatchSize: Int = 512,
              exporter: ExporterConfiguration) {
    self.scheduleDelay = scheduleDelay
    self.exportTimeout = exportTimeout
    self.maxQueueSize = maxQueueSize
    self.maxExportBatchSize = maxExportBatchSize
    self.exporter = exporter
  }
}

/// `periodic`. Times are seconds here and milliseconds in the file.
public struct PeriodicReaderConfiguration {
  /// `interval`.
  public var interval: TimeInterval
  /// `timeout`.
  public var timeout: TimeInterval
  /// `exporter`.
  public var exporter: ExporterConfiguration

  public init(interval: TimeInterval = 60, timeout: TimeInterval = 30, exporter: ExporterConfiguration) {
    self.interval = interval
    self.timeout = timeout
    self.exporter = exporter
  }
}

/// An `exporter`.
public enum ExporterConfiguration {
  /// `otlp_http`.
  case otlpHTTP(OTLPHTTPExporterConfiguration)
  /// `console`: writes each record to standard output.
  case console
}

/// `otlp_http`. An omitted value takes the exporter's own default.
public struct OTLPHTTPExporterConfiguration {
  public enum Encoding: String, Sendable {
    case protobuf
    case json
  }

  public enum Compression: String, Sendable {
    case gzip
    case deflate
    case none
  }

  /// `endpoint`: the full URL, path included, as in the schema.
  public var endpoint: URL
  /// `headers` and `headers_list`.
  public var headers: [(String, String)]
  /// `compression`.
  public var compression: Compression
  /// `timeout`, in seconds here and milliseconds in the file.
  public var timeout: TimeInterval
  /// `encoding`.
  public var encoding: Encoding

  public init(endpoint: URL,
              headers: [(String, String)] = [],
              compression: Compression = .gzip,
              timeout: TimeInterval = 10,
              encoding: Encoding = .json) {
    self.endpoint = endpoint
    self.headers = headers
    self.compression = compression
    self.timeout = timeout
    self.encoding = encoding
  }
}

/// `attribute_limits`. `nil` keeps the SDK's limit.
public struct AttributeLimits: Equatable, Sendable {
  /// `attribute_value_length_limit`.
  public var attributeValueLengthLimit: Int?
  /// `attribute_count_limit`.
  public var attributeCountLimit: Int?

  public init(attributeValueLengthLimit: Int? = nil, attributeCountLimit: Int? = nil) {
    self.attributeValueLengthLimit = attributeValueLengthLimit
    self.attributeCountLimit = attributeCountLimit
  }
}

/// One instrumentation's section, `instrumentation/development.swift.<name>`.
///
/// `enabled` turns it on or off; `nil` follows `InstrumentationConfiguration.defaultEnabled`. The
/// other keys of the section set the instrumentation's existing options, named in snake_case.
/// `configure` runs last, on the instrumentation's own configuration type, for options a file
/// can't express, such as callbacks.
public struct InstrumentationSection<Options> {
  public var enabled: Bool?
  public var configure: ((inout Options) -> Void)?
  package var options: [String: ConfigValue] = [:]

  public init(enabled: Bool? = nil, configure: ((inout Options) -> Void)? = nil) {
    self.enabled = enabled
    self.configure = configure
  }
}

/// `instrumentation/development`: one section per instrumentation, under `swift`.
public struct InstrumentationConfiguration {
  /// Whether a section without `enabled` is on. `OTEL_INSTRUMENTATION_COMMON_DEFAULT_ENABLED`.
  public var defaultEnabled: Bool = true

  /// `app_hang`: hangs, ANRs, jitter and jank.
  public var appHang = InstrumentationSection<AppHangInstrumentationConfiguration>()
  /// `app_launch`: launch and resume spans, and lifecycle events.
  public var appLaunch = InstrumentationSection<AppLaunchInstrumentationConfiguration>()
  /// `vitals`: CPU, memory, battery and thread readings on spans and logs, memory pressure
  /// events and memory metrics.
  public var vitals = InstrumentationSection<VitalsConfig>()
  /// `screen`: screen views and navigation.
  public var screen = InstrumentationSection<ScreenInstrumentationConfiguration>()
  /// `sessions`: `session.id` on every signal, and session start and end events.
  public var sessions = InstrumentationSection<SessionConfig>()
  #if CrashReporting
    /// `crash`: crash reports through KSCrash.
    public var crash = InstrumentationSection<KSCrashInstrumentationConfig>()
  #else
    /// `crash`: crash reports through KSCrash, which need the package's `CrashReporting` trait.
    public var crash = InstrumentationSection<Void>()
  #endif
  /// `url_session`: HTTP client spans with connection detail.
  public var urlSession = InstrumentationSection<URLSessionInstrumentationConfiguration>()
  /// `session_replay`: wireframe replay records, as logs only.
  public var sessionReplay = InstrumentationSection<SessionReplayConfig>()
  #if os(iOS)
    /// `interaction`: taps as `app.widget.click`, with no widget text or coordinates by default.
    public var interaction = InstrumentationSection<InteractionConfiguration>()
  #endif
  /// `signpost`: an `os_signpost` interval for every span, for Instruments.
  public var signpost = InstrumentationSection<Void>()
  /// `metric_kit`: MetricKit diagnostics and metrics.
  public var metricKit = InstrumentationSection<Void>()
  #if !os(watchOS)
    /// `network`: the connection type on every signal, and `network.change` events.
    public var network = InstrumentationSection<NetworkChangeConfig>()
  #endif
  /// `core_data`: fetch, count and save spans.
  public var coreData = InstrumentationSection<Void>()
  /// `audio_session`: audio interruption, route change and media service events.
  public var audioSession = InstrumentationSection<Void>()
  /// `core_ml`: model load and compilation spans.
  public var coreML = InstrumentationSection<Void>()
  /// `users`: the current user's attributes on spans and logs.
  public var users = InstrumentationSection<Void>()

  public init() {}

  func isEnabled<Options>(_ section: InstrumentationSection<Options>) -> Bool {
    section.enabled ?? defaultEnabled
  }
}
