/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// A configuration document as a tree, whatever format it was read from.
package indirect enum ConfigValue: Equatable, Sendable {
  case null
  case bool(Bool)
  case number(Double)
  case string(String)
  case array([ConfigValue])
  case object([String: ConfigValue])

  /// Converts what `JSONSerialization`, `PropertyListSerialization` or a YAML parser returns.
  package init(any value: Any?) {
    switch value {
    case nil, is NSNull:
      self = .null
    case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID():
      self = .bool(number.boolValue)
    case let bool as Bool:
      self = .bool(bool)
    case let number as NSNumber:
      self = .number(number.doubleValue)
    case let int as Int:
      self = .number(Double(int))
    case let double as Double:
      self = .number(double)
    case let string as String:
      self = .string(string)
    case let date as Date:
      self = .string(ISO8601DateFormatter().string(from: date))
    case let array as [Any]:
      self = .array(array.map { ConfigValue(any: $0) })
    case let dictionary as [String: Any]:
      self = .object(dictionary.mapValues { ConfigValue(any: $0) })
    default:
      self = .string(String(describing: value!))
    }
  }

  subscript(key: String) -> ConfigValue? {
    if case let .object(members) = self { return members[key] }
    return nil
  }

  var isNull: Bool { self == .null }

  var objectValue: [String: ConfigValue]? {
    if case let .object(members) = self { return members }
    return nil
  }

  var arrayValue: [ConfigValue]? {
    if case let .array(items) = self { return items }
    return nil
  }

  /// A scalar as text. Substituted values arrive as strings, so every scalar reads as text.
  var stringValue: String? {
    switch self {
    case let .string(string): return string
    case let .bool(bool): return bool ? "true" : "false"
    case let .number(number):
      return number.rounded() == number && abs(number) < 1e15 ? String(Int64(number)) : String(number)
    default: return nil
    }
  }

  /// A boolean, or a string spelled as one (YAML 1.2 core schema, case-insensitive).
  var boolValue: Bool? {
    switch self {
    case let .bool(bool): return bool
    case let .string(string):
      switch string.trimmingCharacters(in: .whitespaces).lowercased() {
      case "true": return true
      case "false": return false
      default: return nil
      }
    default: return nil
    }
  }

  var doubleValue: Double? {
    switch self {
    case let .number(number): return number
    case let .string(string): return Double(string.trimmingCharacters(in: .whitespaces))
    default: return nil
    }
  }

  var intValue: Int? {
    guard let double = doubleValue, double.rounded() == double, abs(double) < 1e15 else { return nil }
    return Int(double)
  }
}

/// Replaces `${VAR}`, `${env:VAR}` and `${VAR:-default}` in every scalar string, as the
/// declarative configuration spec defines, and `$$` with `$`. A variable that is unset or empty
/// and has no default becomes the empty string; a scalar that becomes empty becomes null, so the
/// key reads as absent.
package enum ConfigSubstitution {
  package static func substitute(_ value: ConfigValue, environment: (String) -> String?) -> ConfigValue {
    switch value {
    case let .string(string):
      guard string.contains("$") else { return value }
      let substituted = substitute(string, environment: environment)
      return substituted.isEmpty ? .null : .string(substituted)
    case let .array(items):
      return .array(items.map { substitute($0, environment: environment) })
    case let .object(members):
      return .object(members.mapValues { substitute($0, environment: environment) })
    default:
      return value
    }
  }

  static func substitute(_ string: String, environment: (String) -> String?) -> String {
    var result = ""
    var index = string.startIndex
    while index < string.endIndex {
      let character = string[index]
      let next = string.index(after: index)
      guard character == "$", next < string.endIndex else {
        result.append(character)
        index = next
        continue
      }
      if string[next] == "$" {
        result.append("$")
        index = string.index(after: next)
        continue
      }
      guard string[next] == "{", let close = string[next...].firstIndex(of: "}") else {
        result.append(character)
        index = next
        continue
      }
      var reference = String(string[string.index(after: next) ..< close])
      if reference.hasPrefix("env:") { reference.removeFirst(4) }
      var fallback: String?
      if let separator = reference.range(of: ":-") {
        fallback = String(reference[separator.upperBound...])
        reference = String(reference[..<separator.lowerBound])
      }
      let name = reference.trimmingCharacters(in: .whitespaces)
      if let value = environment(name), !value.isEmpty {
        result += value
      } else {
        result += fallback ?? ""
      }
      index = string.index(after: close)
    }
    return result
  }
}
