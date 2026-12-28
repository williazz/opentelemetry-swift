/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi

/// Why a configuration couldn't be loaded. The agent starts nothing when loading fails.
public enum AgentConfigurationError: Error, CustomStringConvertible {
  /// `file_format` names a major version this SDK doesn't read.
  case unsupportedFileFormat(String)
  /// A key holds a value of the wrong type or outside its range. `path` is the key's path.
  case invalid(path: String, reason: String)
  /// A configuration file couldn't be read or parsed.
  case unreadable(source: String, reason: String)

  public var description: String {
    switch self {
    case let .unsupportedFileFormat(format):
      return "file_format \"\(format)\" isn't supported; this SDK reads 1.x"
    case let .invalid(path, reason):
      return "\(path): \(reason)"
    case let .unreadable(source, reason):
      return "\(source): \(reason)"
    }
  }
}

/// Reads a YAML document. Linking the `OpenTelemetryAgentYAML` product provides one; without it,
/// YAML files are not looked for.
package protocol AgentYAMLDocumentDecoder: AnyObject {
  static func decodeYAML(_ text: String) throws -> Any?
}

/// The Objective-C name of the YAML decoder class, so the core finds it without linking it.
package let agentYAMLDecoderClassName = "OTelAgentYAMLDocumentDecoder"

/// The keys in an app's Info.plist that configure the agent.
package enum AgentInfoPlistKey {
  /// A dictionary in the declarative configuration schema.
  package static let document = "OpenTelemetry"
  /// A dictionary of `OTEL_*` variables, read beneath the process environment.
  package static let environment = "OpenTelemetryEnvironment"
  /// `false` stops `OpenTelemetryAgentAutoStart` from starting the agent.
  package static let autoStart = "OpenTelemetryAutoStart"
}

package enum AgentConfigurationFile {
  /// The file the agent looks for in the main bundle, without its extension.
  package static let bundledName = "opentelemetry-configuration"
}

/// The variables the agent reads, `OTEL_*` and any a document substitutes: from the process
/// environment, then the launch arguments (`-NAME value`, which iOS keeps in the argument domain),
/// then Info.plist's `OpenTelemetryEnvironment` dictionary.
package struct AgentEnvironment {
  package let process: [String: String]
  package let launchArguments: [String: String]
  package let infoPlist: [String: String]

  package init(process: [String: String] = ProcessInfo.processInfo.environment,
               launchArguments: [String: String] = AgentEnvironment.argumentDomain(),
               infoPlist: [String: String] = AgentEnvironment.infoPlistEnvironment(.main)) {
    self.process = process
    self.launchArguments = launchArguments
    self.infoPlist = infoPlist
  }

  package subscript(name: String) -> String? {
    for layer in [process, launchArguments, infoPlist] {
      if let value = layer[name], !value.isEmpty { return value }
    }
    return nil
  }

  package var names: Set<String> {
    Set(process.keys).union(launchArguments.keys).union(infoPlist.keys)
  }

  /// `OTEL_SDK_DISABLED=true` in the process environment, which turns the agent off whatever a
  /// document says: an operator's kill switch.
  package var isKilled: Bool {
    process["OTEL_SDK_DISABLED"]?.trimmingCharacters(in: .whitespaces).lowercased() == "true"
  }

  package static func argumentDomain() -> [String: String] {
    let domain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    var values: [String: String] = [:]
    for (key, value) in domain {
      values[key] = ConfigValue(any: value).stringValue
    }
    return values
  }

  package static func infoPlistEnvironment(_ bundle: Bundle) -> [String: String] {
    guard let dictionary = bundle.object(forInfoDictionaryKey: AgentInfoPlistKey.environment) as? [String: Any] else {
      return [:]
    }
    var values: [String: String] = [:]
    for (key, value) in dictionary {
      values[key] = ConfigValue(any: value).stringValue
    }
    return values
  }
}

/// Where a configuration came from.
package enum AgentConfigurationSource: Equatable {
  case file(URL)
  case infoPlist
  case environment

  package var description: String {
    switch self {
    case let .file(url): return url.lastPathComponent
    case .infoPlist: return "Info.plist \(AgentInfoPlistKey.document)"
    case .environment: return "environment"
    }
  }
}

extension AgentConfiguration {
  /// Loads the configuration the app ships or its environment sets.
  ///
  /// The first document found is used, and only that one:
  ///
  /// 1. the file `OTEL_CONFIG_FILE` names, as an absolute path or one relative to the bundle;
  /// 2. `opentelemetry-configuration.json` in the bundle, or `.yaml` / `.yml` when the
  ///    `OpenTelemetryAgentYAML` product is linked;
  /// 3. the `OpenTelemetry` dictionary in the bundle's Info.plist.
  ///
  /// A document reads environment variables only through `${NAME}` and `${NAME:-default}`, as
  /// the declarative configuration spec requires. Without a document, the configuration comes
  /// from the `OTEL_*` variables of the SDK environment variable spec. Either way,
  /// `OTEL_SDK_DISABLED=true` in the process environment turns the agent off.
  public static func load(bundle: Bundle = .main) throws -> AgentConfiguration {
    try load(bundle: bundle, environment: AgentEnvironment(infoPlist: AgentEnvironment.infoPlistEnvironment(bundle))).configuration
  }

  package static func load(bundle: Bundle, environment: AgentEnvironment) throws -> (configuration: AgentConfiguration, source: AgentConfigurationSource) {
    let (document, source) = try findDocument(bundle: bundle, environment: environment)
    var configuration: AgentConfiguration
    if let document {
      let substituted = ConfigSubstitution.substitute(document) { environment[$0] }
      configuration = try AgentConfigurationDecoder.decode(substituted)
    } else {
      configuration = try AgentConfigurationDecoder.decode(EnvironmentDocument.make(environment))
    }
    if environment.isKilled {
      configuration.disabled = true
    }
    return (configuration, source)
  }

  /// Whether any document exists or an OTLP endpoint is set: what auto-start needs to start.
  package static func hasExplicitConfiguration(bundle: Bundle, environment: AgentEnvironment) -> Bool {
    if environment["OTEL_CONFIG_FILE"] != nil || environment["OTEL_EXPERIMENTAL_CONFIG_FILE"] != nil {
      return true
    }
    if bundledFile(bundle) != nil || bundle.object(forInfoDictionaryKey: AgentInfoPlistKey.document) != nil {
      return true
    }
    return ["", "TRACES_", "METRICS_", "LOGS_"].contains { environment["OTEL_EXPORTER_OTLP_\($0)ENDPOINT"] != nil }
  }

  static func findDocument(bundle: Bundle, environment: AgentEnvironment) throws -> (ConfigValue?, AgentConfigurationSource) {
    if let path = environment["OTEL_CONFIG_FILE"] ?? environment["OTEL_EXPERIMENTAL_CONFIG_FILE"] {
      let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : bundle.bundleURL.appendingPathComponent(path)
      return (try readFile(url), .file(url))
    }
    if let url = bundledFile(bundle) {
      return (try readFile(url), .file(url))
    }
    if let dictionary = bundle.object(forInfoDictionaryKey: AgentInfoPlistKey.document) {
      guard dictionary is [String: Any] else {
        throw AgentConfigurationError.unreadable(source: "Info.plist \(AgentInfoPlistKey.document)", reason: "not a dictionary")
      }
      return (ConfigValue(any: dictionary), .infoPlist)
    }
    return (nil, .environment)
  }

  static func bundledFile(_ bundle: Bundle) -> URL? {
    let extensions = yamlDecoder != nil ? ["json", "yaml", "yml"] : ["json"]
    for fileExtension in extensions {
      if let url = bundle.url(forResource: AgentConfigurationFile.bundledName, withExtension: fileExtension) {
        return url
      }
    }
    return nil
  }

  static var yamlDecoder: AgentYAMLDocumentDecoder.Type? {
    NSClassFromString(agentYAMLDecoderClassName) as? AgentYAMLDocumentDecoder.Type
  }

  static func readFile(_ url: URL) throws -> ConfigValue {
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch {
      throw AgentConfigurationError.unreadable(source: url.lastPathComponent, reason: error.localizedDescription)
    }
    switch url.pathExtension.lowercased() {
    case "json":
      do {
        return ConfigValue(any: try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
      } catch {
        throw AgentConfigurationError.unreadable(source: url.lastPathComponent, reason: "invalid JSON: \(error.localizedDescription)")
      }
    case "yaml", "yml":
      guard let decoder = yamlDecoder else {
        throw AgentConfigurationError.unreadable(source: url.lastPathComponent, reason: "reading YAML needs the OpenTelemetryAgentYAML product")
      }
      guard let text = String(data: data, encoding: .utf8) else {
        throw AgentConfigurationError.unreadable(source: url.lastPathComponent, reason: "not UTF-8")
      }
      do {
        return ConfigValue(any: try decoder.decodeYAML(text))
      } catch {
        throw AgentConfigurationError.unreadable(source: url.lastPathComponent, reason: "invalid YAML: \(error)")
      }
    case "plist":
      do {
        return ConfigValue(any: try PropertyListSerialization.propertyList(from: data, format: nil))
      } catch {
        throw AgentConfigurationError.unreadable(source: url.lastPathComponent, reason: "invalid property list: \(error.localizedDescription)")
      }
    default:
      throw AgentConfigurationError.unreadable(source: url.lastPathComponent, reason: "use a .json, .yaml, .yml or .plist file")
    }
  }
}
