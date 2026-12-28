/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// The `instrumentation/development.swift` section names, in the order the agent installs them.
package enum AgentInstrumentationKey {
  package static let all = [
    "sessions", "users", "vitals", "network", "signpost", "app_launch", "screen", "crash", "url_session",
    "session_replay", "interaction", "app_hang", "metric_kit", "core_data", "audio_session", "core_ml",
  ]
  package static let common = "common"
}

/// Turns a declarative configuration document into an `AgentConfiguration`. Keys this SDK
/// doesn't know are ignored with a debug log, so an older SDK reads a newer document; a known
/// key with a value it can't use is an error.
package enum AgentConfigurationDecoder {
  package static func decode(_ document: ConfigValue) throws -> AgentConfiguration {
    guard let root = document.objectValue else {
      throw AgentConfigurationError.invalid(path: "/", reason: "the document must be a mapping")
    }
    let path = Path()
    try checkFileFormat(root["file_format"])
    ignoreUnknown(root, known: ["file_format", "disabled", "log_level", "resource", "propagator", "tracer_provider",
                                "meter_provider", "logger_provider", "attribute_limits", "instrumentation/development"], at: path)

    var configuration = AgentConfiguration()
    configuration.disabled = try bool(root["disabled"], path + "disabled") ?? false
    if let level = try string(root["log_level"], path + "log_level") {
      configuration.logsDebugMessages = try logsDebugMessages(level, path + "log_level")
    }
    if let resource = root["resource"], !resource.isNull {
      (configuration.resourceAttributes, configuration.resourceSchemaURL) = try decodeResource(resource, path + "resource")
    }
    if let propagator = root["propagator"], !propagator.isNull {
      configuration.propagators = try decodePropagators(propagator, path + "propagator")
    }
    if let tracerProvider = root["tracer_provider"], !tracerProvider.isNull {
      configuration.tracerProvider = try decodeTracerProvider(tracerProvider, path + "tracer_provider")
    }
    if let meterProvider = root["meter_provider"], !meterProvider.isNull {
      configuration.meterProvider = try decodeMeterProvider(meterProvider, path + "meter_provider")
    }
    if let loggerProvider = root["logger_provider"], !loggerProvider.isNull {
      let loggerPath = path + "logger_provider"
      let object = try mapping(loggerProvider, loggerPath)
      ignoreUnknown(object, known: ["processors", "limits", "logger_configurator/development"], at: loggerPath)
      configuration.loggerProvider = LoggerProviderConfiguration(
        processors: try decodeProcessors(object["processors"], loggerPath + "processors", signal: "logs")
      )
    }
    if let limits = root["attribute_limits"], !limits.isNull {
      let limitsPath = path + "attribute_limits"
      let object = try mapping(limits, limitsPath)
      configuration.attributeLimits = AttributeLimits(
        attributeValueLengthLimit: try nonNegativeInt(object["attribute_value_length_limit"], limitsPath + "attribute_value_length_limit"),
        attributeCountLimit: try nonNegativeInt(object["attribute_count_limit"], limitsPath + "attribute_count_limit")
      )
    }
    if let instrumentation = root["instrumentation/development"], !instrumentation.isNull {
      configuration.instrumentation = try decodeInstrumentation(instrumentation, path + "instrumentation/development")
    }
    return configuration
  }

  static func checkFileFormat(_ value: ConfigValue?) throws {
    guard let format = value?.stringValue, !format.isEmpty else {
      throw AgentConfigurationError.invalid(path: "file_format", reason: "required, such as \"1.0\"")
    }
    guard format.split(separator: ".").first == "1" else {
      throw AgentConfigurationError.unsupportedFileFormat(format)
    }
  }

  // MARK: Resource and propagators

  static func decodeResource(_ value: ConfigValue, _ path: Path) throws -> ([String: AttributeValue], String?) {
    let object = try mapping(value, path)
    ignoreUnknown(object, known: ["attributes", "attributes_list", "schema_url", "detection/development", "attribute_filter"], at: path)
    var attributes: [String: AttributeValue] = [:]
    if let list = try string(object["attributes_list"], path + "attributes_list") {
      for (key, value) in try keyValueList(list, path + "attributes_list") {
        attributes[key] = .string(value)
      }
    }
    if let items = object["attributes"], !items.isNull {
      let itemsPath = path + "attributes"
      for (index, item) in try sequence(items, itemsPath).enumerated() {
        let itemPath = itemsPath + "[\(index)]"
        let attribute = try mapping(item, itemPath)
        guard let name = try string(attribute["name"], itemPath + "name"), !name.isEmpty else {
          throw AgentConfigurationError.invalid(path: (itemPath + "name").description, reason: "required")
        }
        attributes[name] = try attributeValue(attribute["value"], type: try string(attribute["type"], itemPath + "type"), itemPath + "value")
      }
    }
    return (attributes, try string(object["schema_url"], path + "schema_url"))
  }

  static func attributeValue(_ value: ConfigValue?, type: String?, _ path: Path) throws -> AttributeValue {
    guard let value, !value.isNull else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "required")
    }
    func scalar(_ value: ConfigValue, _ type: String) throws -> AttributeValue {
      switch type {
      case "string": if let string = value.stringValue { return .string(string) }
      case "bool": if let bool = value.boolValue { return .bool(bool) }
      case "int": if let int = value.intValue { return .int(int) }
      case "double": if let double = value.doubleValue { return .double(double) }
      default: throw AgentConfigurationError.invalid(path: path.description, reason: "unknown type \(type)")
      }
      throw AgentConfigurationError.invalid(path: path.description, reason: "not a \(type)")
    }
    switch type {
    case nil:
      switch value {
      case let .bool(bool): return .bool(bool)
      case let .number(number): return number.rounded() == number && abs(number) < 1e15 ? .int(Int(number)) : .double(number)
      case let .string(string): return .string(string)
      default: throw AgentConfigurationError.invalid(path: path.description, reason: "give arrays a type, such as string_array")
      }
    case let type? where type.hasSuffix("_array"):
      let elementType = String(type.dropLast("_array".count))
      let elements = try sequence(value, path).map { try scalar($0, elementType) }
      switch elementType {
      case "string": return .array(AttributeArray(values: elements))
      case "bool", "int", "double": return .array(AttributeArray(values: elements))
      default: throw AgentConfigurationError.invalid(path: path.description, reason: "unknown type \(type)")
      }
    case let type?:
      return try scalar(value, type)
    }
  }

  static func decodePropagators(_ value: ConfigValue, _ path: Path) throws -> [Propagator] {
    let object = try mapping(value, path)
    ignoreUnknown(object, known: ["composite", "composite_list"], at: path)
    var names: [String] = []
    if let composite = object["composite"], !composite.isNull {
      for (index, item) in try sequence(composite, path + "composite").enumerated() {
        let entry = try mapping(item, path + "composite" + "[\(index)]")
        names += entry.keys
      }
    }
    if let list = try string(object["composite_list"], path + "composite_list") {
      names += list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    var propagators: [Propagator] = []
    for name in names where name != "none" {
      guard let propagator = Propagator(rawValue: name) else {
        throw AgentConfigurationError.invalid(path: path.description, reason: "unsupported propagator \(name)")
      }
      if !propagators.contains(propagator) { propagators.append(propagator) }
    }
    return propagators
  }

  // MARK: Providers

  static func decodeTracerProvider(_ value: ConfigValue, _ path: Path) throws -> TracerProviderConfiguration {
    let object = try mapping(value, path)
    ignoreUnknown(object, known: ["processors", "sampler", "limits", "tracer_configurator/development"], at: path)
    var configuration = TracerProviderConfiguration()
    if let sampler = object["sampler"], !sampler.isNull {
      configuration.sampler = try decodeSampler(sampler, path + "sampler")
    }
    configuration.processors = try decodeProcessors(object["processors"], path + "processors", signal: "traces")
    return configuration
  }

  static func decodeSampler(_ value: ConfigValue, _ path: Path) throws -> SamplerConfiguration {
    let (name, body) = try single(value, path)
    switch name {
    case "always_on": return .alwaysOn
    case "always_off": return .alwaysOff
    case "trace_id_ratio_based":
      let ratio = try double(body[ "ratio"], path + name + "ratio") ?? 1
      guard (0 ... 1).contains(ratio) else {
        throw AgentConfigurationError.invalid(path: (path + name + "ratio").description, reason: "must be from 0 to 1")
      }
      return .traceIDRatioBased(ratio)
    case "parent_based":
      let root = body["root"].flatMap { $0.isNull ? nil : $0 }
      return .parentBased(root: try root.map { try decodeSampler($0, path + name + "root") } ?? .alwaysOn)
    default:
      throw AgentConfigurationError.invalid(path: path.description, reason: "unsupported sampler \(name)")
    }
  }

  static func decodeProcessors(_ value: ConfigValue?, _ path: Path, signal: String) throws -> [ProcessorConfiguration] {
    guard let value, !value.isNull else { return [] }
    return try sequence(value, path).enumerated().map { index, item in
      let itemPath = path + "[\(index)]"
      let (name, body) = try single(item, itemPath)
      switch name {
      case "batch":
        let batchPath = itemPath + "batch"
        let defaults = BatchProcessorConfiguration(exporter: .console)
        return .batch(BatchProcessorConfiguration(
          scheduleDelay: try milliseconds(body["schedule_delay"], batchPath + "schedule_delay") ?? defaults.scheduleDelay,
          exportTimeout: try milliseconds(body["export_timeout"], batchPath + "export_timeout") ?? defaults.exportTimeout,
          maxQueueSize: try positiveInt(body["max_queue_size"], batchPath + "max_queue_size") ?? defaults.maxQueueSize,
          maxExportBatchSize: try positiveInt(body["max_export_batch_size"], batchPath + "max_export_batch_size") ?? defaults.maxExportBatchSize,
          exporter: try decodeExporter(body["exporter"], batchPath + "exporter", signal: signal)
        ))
      case "simple":
        return .simple(try decodeExporter(body["exporter"], itemPath + "simple" + "exporter", signal: signal))
      default:
        throw AgentConfigurationError.invalid(path: itemPath.description, reason: "unsupported processor \(name)")
      }
    }
  }

  static func decodeMeterProvider(_ value: ConfigValue, _ path: Path) throws -> MeterProviderConfiguration {
    let object = try mapping(value, path)
    ignoreUnknown(object, known: ["readers", "views", "exemplar_filter", "meter_configurator/development"], at: path)
    guard let readers = object["readers"], !readers.isNull else { return MeterProviderConfiguration() }
    let readersPath = path + "readers"
    return MeterProviderConfiguration(readers: try sequence(readers, readersPath).enumerated().map { index, item in
      let itemPath = readersPath + "[\(index)]"
      let (name, body) = try single(item, itemPath)
      guard name == "periodic" else {
        throw AgentConfigurationError.invalid(path: itemPath.description, reason: "unsupported reader \(name); use periodic")
      }
      let periodicPath = itemPath + name
      let defaults = PeriodicReaderConfiguration(exporter: .console)
      return PeriodicReaderConfiguration(
        interval: try milliseconds(body["interval"], periodicPath + "interval") ?? defaults.interval,
        timeout: try milliseconds(body["timeout"], periodicPath + "timeout") ?? defaults.timeout,
        exporter: try decodeExporter(body["exporter"], periodicPath + "exporter", signal: "metrics")
      )
    })
  }

  static func decodeExporter(_ value: ConfigValue?, _ path: Path, signal: String) throws -> ExporterConfiguration {
    guard let value, !value.isNull else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "required")
    }
    let (name, body) = try single(value, path)
    switch name {
    case "console":
      return .console
    case "otlp_http":
      let exporterPath = path + name
      ignoreUnknown(body, known: ["endpoint", "headers", "headers_list", "compression", "timeout", "encoding", "tls",
                                  "temporality_preference", "default_histogram_aggregation"], at: exporterPath)
      let endpointText = try string(body["endpoint"], exporterPath + "endpoint") ?? "http://localhost:4318/v1/\(signal)"
      guard let endpoint = URL(string: endpointText), endpoint.scheme == "http" || endpoint.scheme == "https" else {
        throw AgentConfigurationError.invalid(path: (exporterPath + "endpoint").description, reason: "not an http or https URL")
      }
      var headers: [(String, String)] = []
      if let list = try string(body["headers_list"], exporterPath + "headers_list") {
        headers = try keyValueList(list, exporterPath + "headers_list")
      }
      if let items = body["headers"], !items.isNull {
        for (index, item) in try sequence(items, exporterPath + "headers").enumerated() {
          let itemPath = exporterPath + "headers" + "[\(index)]"
          let header = try mapping(item, itemPath)
          guard let name = try string(header["name"], itemPath + "name"), let value = try string(header["value"], itemPath + "value") else {
            throw AgentConfigurationError.invalid(path: itemPath.description, reason: "name and value are required")
          }
          headers.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
          headers.append((name, value))
        }
      }
      let defaults = OTLPHTTPExporterConfiguration(endpoint: endpoint)
      return .otlpHTTP(OTLPHTTPExporterConfiguration(
        endpoint: endpoint,
        headers: headers,
        compression: try enumeration(body["compression"], exporterPath + "compression") ?? defaults.compression,
        timeout: try milliseconds(body["timeout"], exporterPath + "timeout") ?? defaults.timeout,
        encoding: try enumeration(body["encoding"], exporterPath + "encoding") ?? defaults.encoding
      ))
    default:
      throw AgentConfigurationError.invalid(path: path.description, reason: "unsupported exporter \(name); use otlp_http or console")
    }
  }

  // MARK: Instrumentation

  static func decodeInstrumentation(_ value: ConfigValue, _ path: Path) throws -> InstrumentationConfiguration {
    let object = try mapping(value, path)
    var configuration = InstrumentationConfiguration()
    guard let swift = object["swift"], !swift.isNull else { return configuration }
    let swiftPath = path + "swift"
    let sections = try mapping(swift, swiftPath)
    ignoreUnknown(sections, known: Set(AgentInstrumentationKey.all + [AgentInstrumentationKey.common]), at: swiftPath)
    if let common = sections[AgentInstrumentationKey.common], !common.isNull {
      configuration.defaultEnabled = try bool(try mapping(common, swiftPath + "common")["default_enabled"],
                                              swiftPath + "common" + "default_enabled") ?? true
    }
    for key in AgentInstrumentationKey.all {
      guard let section = sections[key], !section.isNull else { continue }
      let sectionPath = swiftPath + key
      var options = try mapping(section, sectionPath)
      let enabled = try bool(options.removeValue(forKey: "enabled"), sectionPath + "enabled")
      configuration.setSection(key, enabled: enabled, options: options)
    }
    return configuration
  }

  // MARK: Values

  package struct Path: CustomStringConvertible {
    var components: [String] = []
    static func + (path: Path, component: String) -> Path {
      Path(components: path.components + [component])
    }

    package var description: String {
      components.isEmpty ? "/" : components.joined(separator: ".").replacingOccurrences(of: ".[", with: "[")
    }
  }

  static func ignoreUnknown(_ object: [String: ConfigValue], known: Set<String>, at path: Path) {
    for key in object.keys where !known.contains(key) {
      InternalLogger.debug("OpenTelemetryAgent ignores \((path + key).description), which this SDK doesn't read.")
    }
  }

  static func mapping(_ value: ConfigValue, _ path: Path) throws -> [String: ConfigValue] {
    if value.isNull { return [:] }
    guard let object = value.objectValue else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must be a mapping")
    }
    return object
  }

  static func sequence(_ value: ConfigValue, _ path: Path) throws -> [ConfigValue] {
    guard let items = value.arrayValue else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must be a sequence")
    }
    return items
  }

  /// A mapping with exactly one key, such as `{ batch: {...} }` or `{ always_on: }`.
  static func single(_ value: ConfigValue, _ path: Path) throws -> (String, [String: ConfigValue]) {
    let object = try mapping(value, path)
    guard object.count == 1, let (name, body) = object.first else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must have exactly one key")
    }
    return (name, try mapping(body, path + name))
  }

  /// The SDK's internal logger logs errors only, or every level: a `log_level` at `info` or
  /// below asks for the second.
  static func logsDebugMessages(_ level: String, _ path: Path) throws -> Bool {
    let name = level.lowercased().trimmingCharacters(in: .decimalDigits)
    switch name {
    case "trace", "debug", "info": return true
    case "warn", "error", "fatal": return false
    default: throw AgentConfigurationError.invalid(path: path.description, reason: "\(level) isn't a severity such as debug, info, warn or error")
    }
  }

  static func string(_ value: ConfigValue?, _ path: Path) throws -> String? {
    guard let value, !value.isNull else { return nil }
    guard let string = value.stringValue else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must be a scalar")
    }
    return string
  }

  static func bool(_ value: ConfigValue?, _ path: Path) throws -> Bool? {
    guard let value, !value.isNull else { return nil }
    guard let bool = value.boolValue else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must be true or false")
    }
    return bool
  }

  static func double(_ value: ConfigValue?, _ path: Path) throws -> Double? {
    guard let value, !value.isNull else { return nil }
    guard let double = value.doubleValue, double.isFinite else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must be a number")
    }
    return double
  }

  static func nonNegativeInt(_ value: ConfigValue?, _ path: Path) throws -> Int? {
    guard let value, !value.isNull else { return nil }
    guard let int = value.intValue, int >= 0 else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must be a whole number of at least 0")
    }
    return int
  }

  static func positiveInt(_ value: ConfigValue?, _ path: Path) throws -> Int? {
    guard let int = try nonNegativeInt(value, path) else { return nil }
    guard int > 0 else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "must be above 0")
    }
    return int
  }

  /// A time the schema gives in milliseconds, as seconds.
  static func milliseconds(_ value: ConfigValue?, _ path: Path) throws -> TimeInterval? {
    try nonNegativeInt(value, path).map { TimeInterval($0) / 1000 }
  }

  static func enumeration<Value: RawRepresentable>(_ value: ConfigValue?, _ path: Path) throws -> Value? where Value.RawValue == String {
    guard let text = try string(value, path) else { return nil }
    guard let result = Value(rawValue: text.lowercased()) else {
      throw AgentConfigurationError.invalid(path: path.description, reason: "unsupported value \(text)")
    }
    return result
  }

  /// `key=value,key2=value2`, percent-decoded, as `OTEL_RESOURCE_ATTRIBUTES` and
  /// `OTEL_EXPORTER_OTLP_HEADERS` are written.
  static func keyValueList(_ list: String, _ path: Path) throws -> [(String, String)] {
    try list.split(separator: ",").compactMap { pair in
      let trimmed = pair.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty { return nil }
      guard let separator = trimmed.firstIndex(of: "=") else {
        throw AgentConfigurationError.invalid(path: path.description, reason: "each entry must be key=value")
      }
      let key = trimmed[..<separator].trimmingCharacters(in: .whitespaces)
      let value = trimmed[trimmed.index(after: separator)...].trimmingCharacters(in: .whitespaces)
      return (key.removingPercentEncoding ?? key, value.removingPercentEncoding ?? value)
    }
  }
}

extension InstrumentationConfiguration {
  mutating func setSection(_ key: String, enabled: Bool?, options: [String: ConfigValue]) {
    func set<Options>(_ section: inout InstrumentationSection<Options>) {
      section.enabled = enabled
      section.options = options
    }
    switch key {
    case "app_hang": set(&appHang)
    case "app_launch": set(&appLaunch)
    case "vitals": set(&vitals)
    case "screen": set(&screen)
    case "sessions": set(&sessions)
    case "crash": set(&crash)
    case "url_session": set(&urlSession)
    case "session_replay": set(&sessionReplay)
    case "interaction":
      #if os(iOS)
        set(&interaction)
      #endif
    case "signpost": set(&signpost)
    case "metric_kit": set(&metricKit)
    case "network":
      #if !os(watchOS)
        set(&network)
      #endif
    case "core_data": set(&coreData)
    case "audio_session": set(&audioSession)
    case "core_ml": set(&coreML)
    case "users": set(&users)
    default: break
    }
  }
}
