/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Builds a declarative configuration document from the `OTEL_*` variables of the SDK environment
/// variable spec, so a configuration from the environment goes through the same decoder as a file.
///
/// A variable that isn't set leaves its key out, and the key then takes the SDK's default.
/// Module sections follow the Java agent's naming: `OTEL_INSTRUMENTATION_<SECTION>_<OPTION>`,
/// such as `OTEL_INSTRUMENTATION_APP_HANG_ENABLED`, and
/// `OTEL_INSTRUMENTATION_COMMON_DEFAULT_ENABLED`.
package enum EnvironmentDocument {
  package static func make(_ environment: AgentEnvironment) -> ConfigValue {
    var root: [String: ConfigValue] = ["file_format": .string("1.0")]
    if let disabled = environment["OTEL_SDK_DISABLED"] {
      root["disabled"] = .string(disabled)
    }
    if let level = environment["OTEL_LOG_LEVEL"] {
      root["log_level"] = .string(level)
    }

    var resource: [String: ConfigValue] = [:]
    if let list = environment["OTEL_RESOURCE_ATTRIBUTES"] {
      resource["attributes_list"] = .string(list)
    }
    if let serviceName = environment["OTEL_SERVICE_NAME"] {
      resource["attributes"] = .array([.object(["name": .string("service.name"), "value": .string(serviceName)])])
    }
    if !resource.isEmpty { root["resource"] = .object(resource) }

    if let propagators = environment["OTEL_PROPAGATORS"] {
      root["propagator"] = .object(["composite_list": .string(propagators)])
    }

    if let processors = processors(for: "traces", batchPrefix: "OTEL_BSP_", environment) {
      var tracerProvider: [String: ConfigValue] = ["processors": .array(processors)]
      if let sampler = sampler(environment) { tracerProvider["sampler"] = sampler }
      root["tracer_provider"] = .object(tracerProvider)
    }
    if let processors = processors(for: "logs", batchPrefix: "OTEL_BLRP_", environment) {
      root["logger_provider"] = .object(["processors": .array(processors)])
    }
    if let exporters = exporters(for: "metrics", environment) {
      let readers: [ConfigValue] = exporters.map { exporter in
        var periodic: [String: ConfigValue] = ["exporter": exporter]
        periodic["interval"] = environment["OTEL_METRIC_EXPORT_INTERVAL"].map(ConfigValue.string)
        periodic["timeout"] = environment["OTEL_METRIC_EXPORT_TIMEOUT"].map(ConfigValue.string)
        return .object(["periodic": .object(periodic)])
      }
      root["meter_provider"] = .object(["readers": .array(readers)])
    }

    var limits: [String: ConfigValue] = [:]
    limits["attribute_value_length_limit"] = environment["OTEL_ATTRIBUTE_VALUE_LENGTH_LIMIT"].map(ConfigValue.string)
    limits["attribute_count_limit"] = environment["OTEL_ATTRIBUTE_COUNT_LIMIT"].map(ConfigValue.string)
    if !limits.isEmpty { root["attribute_limits"] = .object(limits) }

    let sections = instrumentationSections(environment)
    if !sections.isEmpty {
      root["instrumentation/development"] = .object(["swift": .object(sections)])
    }
    return .object(root)
  }

  static func processors(for signal: String, batchPrefix: String, _ environment: AgentEnvironment) -> [ConfigValue]? {
    exporters(for: signal, environment).map { exporters in
      exporters.map { exporter in
        var batch: [String: ConfigValue] = ["exporter": exporter]
        batch["schedule_delay"] = environment[batchPrefix + "SCHEDULE_DELAY"].map(ConfigValue.string)
        batch["export_timeout"] = environment[batchPrefix + "EXPORT_TIMEOUT"].map(ConfigValue.string)
        batch["max_queue_size"] = environment[batchPrefix + "MAX_QUEUE_SIZE"].map(ConfigValue.string)
        batch["max_export_batch_size"] = environment[batchPrefix + "MAX_EXPORT_BATCH_SIZE"].map(ConfigValue.string)
        return .object(["batch": .object(batch)])
      }
    }
  }

  /// The exporters `OTEL_<SIGNAL>_EXPORTER` names, `otlp` when it isn't set, or nil for `none`.
  static func exporters(for signal: String, _ environment: AgentEnvironment) -> [ConfigValue]? {
    let names = (environment["OTEL_\(signal.uppercased())_EXPORTER"] ?? "otlp")
      .split(separator: ",")
      .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
      .filter { !$0.isEmpty }
    if names.isEmpty || names.contains("none") { return nil }
    return names.map { name in
      switch name {
      case "otlp": return otlp(signal: signal, environment)
      case "console": return .object(["console": .null])
      default: return .object([name: .null])
      }
    }
  }

  static func otlp(signal: String, _ environment: AgentEnvironment) -> ConfigValue {
    let prefix = "OTEL_EXPORTER_OTLP_\(signal.uppercased())_"
    func setting(_ name: String) -> String? {
      environment[prefix + name] ?? environment["OTEL_EXPORTER_OTLP_" + name]
    }
    var exporter: [String: ConfigValue] = [:]
    if let endpoint = environment[prefix + "ENDPOINT"] {
      exporter["endpoint"] = .string(endpoint)
    } else if let base = environment["OTEL_EXPORTER_OTLP_ENDPOINT"] {
      exporter["endpoint"] = .string((base.hasSuffix("/") ? base : base + "/") + "v1/\(signal)")
    }
    exporter["headers_list"] = setting("HEADERS").map(ConfigValue.string)
    exporter["compression"] = setting("COMPRESSION").map(ConfigValue.string)
    exporter["timeout"] = setting("TIMEOUT").map(ConfigValue.string)
    switch setting("PROTOCOL")?.lowercased() {
    case nil:
      break
    case "http/protobuf":
      exporter["encoding"] = .string("protobuf")
    case "http/json":
      exporter["encoding"] = .string("json")
    case let other?:
      return .object(["otlp_\(other.replacingOccurrences(of: "/", with: "_"))": .object(exporter)])
    }
    return .object(["otlp_http": .object(exporter)])
  }

  static func sampler(_ environment: AgentEnvironment) -> ConfigValue? {
    guard let name = environment["OTEL_TRACES_SAMPLER"]?.lowercased() else { return nil }
    let ratio: ConfigValue = .object(["trace_id_ratio_based": .object(["ratio": .string(environment["OTEL_TRACES_SAMPLER_ARG"] ?? "1")])])
    func parentBased(_ root: ConfigValue) -> ConfigValue { .object(["parent_based": .object(["root": root])]) }
    switch name {
    case "always_on": return .object(["always_on": .null])
    case "always_off": return .object(["always_off": .null])
    case "traceidratio": return ratio
    case "parentbased_always_on": return parentBased(.object(["always_on": .null]))
    case "parentbased_always_off": return parentBased(.object(["always_off": .null]))
    case "parentbased_traceidratio": return parentBased(ratio)
    default: return .object([name: .null])
    }
  }

  static func instrumentationSections(_ environment: AgentEnvironment) -> [String: ConfigValue] {
    let prefix = "OTEL_INSTRUMENTATION_"
    let keys = (AgentInstrumentationKey.all + [AgentInstrumentationKey.common]).sorted { $0.count > $1.count }
    var sections: [String: [String: ConfigValue]] = [:]
    for name in environment.names where name.hasPrefix(prefix) {
      let rest = name.dropFirst(prefix.count)
      guard let key = keys.first(where: { rest.hasPrefix($0.uppercased() + "_") }),
            let value = environment[name] else { continue }
      let option = rest.dropFirst(key.count + 1).lowercased()
      sections[key, default: [:]][option] = .string(value)
    }
    return sections.mapValues { .object($0) }
  }
}
