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

/// Reads one section's options. Durations are milliseconds, as everywhere in the schema.
struct OptionReader {
  let path: AgentConfigurationDecoder.Path
  private var options: [String: ConfigValue]

  init(_ section: String, _ options: [String: ConfigValue]) {
    path = AgentConfigurationDecoder.Path() + "instrumentation/development" + "swift" + section
    self.options = options
  }

  private mutating func take(_ key: String) -> (ConfigValue?, AgentConfigurationDecoder.Path) {
    (options.removeValue(forKey: key), path + key)
  }

  mutating func bool(_ key: String) throws -> Bool? {
    let (value, path) = take(key)
    return try AgentConfigurationDecoder.bool(value, path)
  }

  mutating func double(_ key: String, in range: ClosedRange<Double>? = nil) throws -> Double? {
    let (value, path) = take(key)
    guard let double = try AgentConfigurationDecoder.double(value, path) else { return nil }
    if let range, !range.contains(double) {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must be from \(range.lowerBound) to \(range.upperBound)")
    }
    return double
  }

  mutating func int(_ key: String) throws -> Int? {
    let (value, path) = take(key)
    return try AgentConfigurationDecoder.nonNegativeInt(value, path)
  }

  /// A duration in milliseconds, as seconds. Fractions are allowed.
  mutating func milliseconds(_ key: String) throws -> TimeInterval? {
    let (value, path) = take(key)
    guard let double = try AgentConfigurationDecoder.double(value, path) else { return nil }
    guard double >= 0 else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must be at least 0 milliseconds")
    }
    return double / 1000
  }

  mutating func string(_ key: String) throws -> String? {
    let (value, path) = take(key)
    return try AgentConfigurationDecoder.string(value, path)
  }

  mutating func strings(_ key: String) throws -> [String]? {
    let (value, path) = take(key)
    guard let value, !value.isNull else { return nil }
    if let list = value.stringValue {
      return list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    return try AgentConfigurationDecoder.sequence(value, path).enumerated().map { index, item in
      guard let string = item.stringValue else {
        throw AgentConfigurationError.invalid(path: (path + "[\(index)]").description, reason: "must be a scalar")
      }
      return string
    }
  }

  mutating func choice<Value>(_ key: String, _ choices: [String: Value]) throws -> Value? {
    let (value, path) = take(key)
    guard let text = try AgentConfigurationDecoder.string(value, path) else { return nil }
    guard let result = choices[text.lowercased()] else {
      throw AgentConfigurationError.invalid(path: path.description,
                                            reason: "must be one of \(choices.keys.sorted().joined(separator: ", "))")
    }
    return result
  }

  /// Logs the keys no option read.
  func finish() {
    AgentConfigurationDecoder.ignoreUnknown(options, known: [], at: path)
  }
}

/// Builds each instrumentation's own configuration from its section: the module's defaults, then
/// the section's options, then its `configure` closure.
enum InstrumentationOptions {
  static func appHang(_ section: InstrumentationSection<AppHangInstrumentationConfiguration>) throws -> AppHangInstrumentationConfiguration {
    var reader = OptionReader("app_hang", section.options)
    var configuration = AppHangInstrumentationConfiguration()
    if let value = try reader.milliseconds("hang_threshold") { configuration.hangThreshold = value }
    if let value = try reader.milliseconds("stack_trace_threshold") { configuration.stackTraceThreshold = value }
    if let value = try reader.milliseconds("anr_threshold") { configuration.anrThreshold = value }
    if let value = try reader.double("jitter_busy_rate", in: 0 ... 1) { configuration.jitterBusyRate = value }
    if let value = try reader.double("jitter_hitch_time_ratio", in: 0 ... 1) { configuration.jitterHitchTimeRatio = value }
    if let value = try reader.milliseconds("jitter_period") { configuration.jitterPeriod = value }
    if let value = try reader.milliseconds("poll_interval") { configuration.pollInterval = value }
    if let value = try reader.bool("captures_stack_trace") { configuration.capturesStackTrace = value }
    if let value = try reader.int("max_frames") { configuration.maxFrames = value }
    if let value = try reader.bool("includes_symbol_names") { configuration.includesSymbolNames = value }
    if let value = try reader.bool("records_hangs_while_traced") { configuration.recordsHangsWhileTraced = value }
    reader.finish()
    section.configure?(&configuration)
    return configuration
  }

  static func appLaunch(_ section: InstrumentationSection<AppLaunchInstrumentationConfiguration>) throws -> AppLaunchInstrumentationConfiguration {
    var reader = OptionReader("app_launch", section.options)
    var configuration = AppLaunchInstrumentationConfiguration()
    let launchTypes: [String: AppLaunchInstrumentationConfiguration.LaunchType] =
      ["cold": .cold, "warm": .warm, "resume": .resume, "prewarmed": .prewarmed]
    if let names = try reader.strings("launch_types") {
      configuration.launchTypes = try Set(names.map { name in
        guard let type = launchTypes[name.lowercased()] else {
          throw AgentConfigurationError.invalid(path: (reader.path + "launch_types").description,
                                                reason: "\(name) isn't one of cold, warm, resume, prewarmed")
        }
        return type
      })
    }
    if let value = try reader.milliseconds("max_launch_duration") { configuration.maxLaunchDuration = value }
    if let value = try reader.double("cold_page_in_ratio", in: 0 ... 1) { configuration.coldPageInRatio = value }
    if let value = try reader.choice("first_frame", ["after_activation": AppLaunchInstrumentationConfiguration.FirstFrame.afterActivation,
                                                     "first_commit": .firstCommit]) {
      configuration.firstFrame = value
    }
    if let value = try reader.bool("records_lifecycle_events") { configuration.recordsLifecycleEvents = value }
    reader.finish()
    section.configure?(&configuration)
    return configuration
  }

  static func vitals(_ section: InstrumentationSection<VitalsConfig>) throws -> VitalsConfig {
    var reader = OptionReader("vitals", section.options)
    let defaults = VitalsConfig()
    var configuration = VitalsConfig(
      cpu: try reader.bool("cpu") ?? defaults.cpu,
      memory: try reader.bool("memory") ?? defaults.memory,
      battery: try reader.bool("battery") ?? defaults.battery,
      thread: try reader.bool("thread") ?? defaults.thread,
      enablesBatteryMonitoring: try reader.bool("enables_battery_monitoring") ?? defaults.enablesBatteryMonitoring,
      cpuExpiration: try reader.milliseconds("cpu_expiration") ?? defaults.cpuExpiration,
      memoryExpiration: try reader.milliseconds("memory_expiration") ?? defaults.memoryExpiration,
      batteryExpiration: try reader.milliseconds("battery_expiration") ?? defaults.batteryExpiration
    )
    reader.finish()
    section.configure?(&configuration)
    return configuration
  }

  static func screen(_ section: InstrumentationSection<ScreenInstrumentationConfiguration>) throws -> ScreenInstrumentationConfiguration {
    var reader = OptionReader("screen", section.options)
    var configuration = ScreenInstrumentationConfiguration()
    if let value = try reader.bool("records_navigation") { configuration.recordsNavigation = value }
    if let value = try reader.bool("records_time_to_first_draw") { configuration.recordsTimeToFirstDraw = value }
    let tracksUIKit = try reader.bool("uikit")
    let tracksHostingControllers = try reader.bool("tracks_hosting_controllers")
    if tracksUIKit == false {
      configuration.uiKit = nil
    } else if let tracksHostingControllers {
      configuration.uiKit = ScreenInstrumentationConfiguration.UIKitOptions(tracksHostingControllers: tracksHostingControllers)
    }
    reader.finish()
    section.configure?(&configuration)
    return configuration
  }

  static func sessions(_ section: InstrumentationSection<SessionConfig>) throws -> SessionConfig {
    var reader = OptionReader("sessions", section.options)
    let defaults = SessionConfig.default
    let sampleRate = try reader.double("sample_rate", in: 0 ... 1)
    var configuration = SessionConfig(
      sessionTimeout: try reader.milliseconds("session_timeout") ?? defaults.sessionTimeout,
      maxLifetime: try reader.milliseconds("max_lifetime") ?? defaults.maxLifetime,
      restorePersistedSession: try reader.bool("restore_persisted_session") ?? defaults.restorePersistedSession,
      sampler: sampleRate.map { RatioSessionSampler(ratio: $0) as any SessionSampler } ?? defaults.sampler
    )
    reader.finish()
    section.configure?(&configuration)
    return configuration
  }

  #if CrashReporting
    static func crash(_ section: InstrumentationSection<KSCrashInstrumentationConfig>) throws -> KSCrashInstrumentationConfig {
      var reader = OptionReader("crash", section.options)
      var configuration = KSCrashInstrumentationConfig.default
      if let value = try reader.int("max_stack_trace_bytes") { configuration.maxStackTraceBytes = value }
      if let value = try reader.choice("crash_event_name", ["device.crash": CrashEventName.deviceCrash, "app.crash": .appCrash]) {
        configuration.crashEventName = value
      }
      reader.finish()
      section.configure?(&configuration)
      return configuration
    }
  #else
    static func crash(_ section: InstrumentationSection<Void>) throws -> Bool {
      OptionReader("crash", section.options).finish()
      return true
    }
  #endif

  /// Reads the file's options. The configuration's tracer is read from the global provider when
  /// it's created, so `finishURLSession` makes the one that's installed, once the agent's
  /// provider is registered.
  static func urlSession(_ section: InstrumentationSection<URLSessionInstrumentationConfiguration>) throws -> URLSessionOptions {
    var reader = OptionReader("url_session", section.options)
    let semanticConvention = try reader.choice("semantic_convention", ["old": HTTPSemanticConvention.old,
                                                                         "stable": .stable,
                                                                         "dup": .httpDup,
                                                                         "http/dup": .httpDup])
    let options = URLSessionOptions(
      maxRecordedPayloadSize: try reader.int("max_recorded_payload_size"),
      ignoredClassPrefixes: try reader.strings("ignored_class_prefixes"),
      semanticConvention: semanticConvention ?? .old,
      instrumentsSessionDelegatesOnResume: try reader.bool("instruments_session_delegates_on_resume") ?? true
    )
    reader.finish()
    return options
  }

  /// `excludedURLs` are the exporters' endpoints: a request to one is never instrumented, or
  /// each export would make a span that makes another export.
  static func finishURLSession(_ options: URLSessionOptions,
                               _ section: InstrumentationSection<URLSessionInstrumentationConfiguration>,
                               excludedURLs: Set<URL>) -> URLSessionInstrumentationConfiguration {
    var configuration = URLSessionInstrumentationConfiguration(
      maxRecordedPayloadSize: options.maxRecordedPayloadSize,
      ignoredClassPrefixes: options.ignoredClassPrefixes,
      semanticConvention: options.semanticConvention,
      instrumentsSessionDelegatesOnResume: options.instrumentsSessionDelegatesOnResume
    )
    section.configure?(&configuration)
    let hostFilter = configuration.shouldInstrument
    configuration.shouldInstrument = { request in
      if let url = request.url, excludedURLs.contains(url) { return false }
      return hostFilter?(request) ?? true
    }
    return configuration
  }

  static func sessionReplay(_ section: InstrumentationSection<SessionReplayConfig>) throws -> SessionReplayConfig {
    var reader = OptionReader("session_replay", section.options)
    var configuration = SessionReplayConfig()
    if let value = try reader.double("sample_rate", in: 0 ... 1) { configuration.sampleRate = value }
    if let value = try reader.choice("text_masking", ["all": ReplayPrivacy.TextMasking.all, "inputs": .inputs, "none": .none]) {
      configuration.privacy.text = value
    }
    if let value = try reader.choice("images", ["placeholder": ReplayPrivacy.ImageCapture.placeholder, "content": .content]) {
      configuration.privacy.images = value
    }
    if let value = try reader.choice("maps", ["placeholder": ReplayPrivacy.MapCapture.placeholder, "camera": .camera]) {
      configuration.privacy.maps = value
    }
    if let value = try reader.choice("video", ["state": ReplayPrivacy.VideoCapture.state, "source": .source]) {
      configuration.privacy.video = value
    }
    if let value = try reader.milliseconds("minimum_interval") { configuration.minimumInterval = value }
    if let value = try reader.milliseconds("maximum_interval") { configuration.maximumInterval = value }
    if let value = try reader.double("main_thread_budget", in: 0 ... 1) { configuration.mainThreadBudget = value }
    if let value = try reader.milliseconds("full_snapshot_interval") { configuration.fullSnapshotInterval = value }
    if let value = try reader.int("maximum_wireframes") { configuration.maximumWireframes = value }
    if let value = try reader.int("maximum_image_dimension") { configuration.maximumImageDimension = value }
    if let value = try reader.bool("records_touches") { configuration.recordsTouches = value }
    if let value = try reader.int("web_view_bytes_per_minute") { configuration.webViewBytesPerMinute = value }
    reader.finish()
    section.configure?(&configuration)
    // Rebuilt through the initializer, which clamps every value to the range replay supports.
    return SessionReplayConfig(sampleRate: configuration.sampleRate, privacy: configuration.privacy,
                               minimumInterval: configuration.minimumInterval, maximumInterval: configuration.maximumInterval,
                               mainThreadBudget: configuration.mainThreadBudget,
                               fullSnapshotInterval: configuration.fullSnapshotInterval,
                               maximumWireframes: configuration.maximumWireframes,
                               maximumImageDimension: configuration.maximumImageDimension,
                               recordsTouches: configuration.recordsTouches,
                               webViewBytesPerMinute: configuration.webViewBytesPerMinute)
  }

  #if os(iOS)
    static func interaction(_ section: InstrumentationSection<InteractionConfiguration>) throws -> InteractionConfiguration {
      var reader = OptionReader("interaction", section.options)
      var configuration = InteractionConfiguration()
      if let value = try reader.bool("captures_widget_name") { configuration.capturesWidgetName = value }
      if let value = try reader.bool("captures_coordinates") { configuration.capturesCoordinates = value }
      if let value = try reader.bool("captures_screen_clicks") { configuration.capturesScreenClicks = value }
      if let value = try reader.double("tap_slop") { configuration.tapSlop = value }
      reader.finish()
      section.configure?(&configuration)
      return configuration
    }
  #endif

  #if !os(watchOS)
    static func network(_ section: InstrumentationSection<NetworkChangeConfig>) throws -> NetworkChangeConfig {
      var reader = OptionReader("network", section.options)
      let defaults = NetworkChangeConfig()
      var configuration = NetworkChangeConfig(burst: try reader.int("burst") ?? defaults.burst,
                                              interval: try reader.milliseconds("interval") ?? defaults.interval)
      reader.finish()
      section.configure?(&configuration)
      return configuration
    }
  #endif

  static func metricKit(_ section: InstrumentationSection<Void>) throws -> Bool {
    var reader = OptionReader("metric_kit", section.options)
    let useAppleStacktraceFormat = try reader.bool("use_apple_stacktrace_format") ?? false
    reader.finish()
    return useAppleStacktraceFormat
  }

  /// A section with no options: anything but `enabled` is logged and ignored.
  static func none(_ key: String, _ section: InstrumentationSection<Void>) {
    OptionReader(key, section.options).finish()
  }
}

/// Samples `ratio` of sessions, decided from the session id so every signal agrees.
struct RatioSessionSampler: SessionSampler {
  let ratio: Double

  func samplingDecision(for sessionId: String) -> SessionSamplingDecision {
    if ratio >= 1 { return .sampled }
    if ratio <= 0 { return .notSampled }
    var hash: UInt64 = 0xCBF2_9CE4_8422_2325
    for byte in sessionId.utf8 {
      hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3
    }
    return Double(hash % 1_000_000) / 1_000_000 < ratio ? .sampled : .notSampled
  }
}

struct URLSessionOptions {
  let maxRecordedPayloadSize: Int?
  let ignoredClassPrefixes: [String]?
  let semanticConvention: HTTPSemanticConvention
  let instrumentsSessionDelegatesOnResume: Bool
}
