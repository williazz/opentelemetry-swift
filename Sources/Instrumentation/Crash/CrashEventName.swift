/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if CrashReporting

import KSCrashReportModel
import OpenTelemetryApi

/// The event a crash is reported as.
public enum CrashEventName: String, Sendable {
  /// `device.crash`, the event this instrumentation has always emitted.
  case deviceCrash = "device.crash"

  /// `app.crash`, the crash event of the OpenTelemetry client-side semantic conventions:
  /// https://github.com/open-telemetry/semantic-conventions-client-side/blob/b445d40e030b453b480b8829a5755f5d02e04ef2/model/app/events.yaml
  /// It adds the attributes the conventions ask for when a later launch reports the crash:
  /// `app.crash.id`, `app.build_id`, `os.name`, `os.version` and `service.version` of the run
  /// that crashed.
  case appCrash = "app.crash"

  /// The attributes `app.crash` adds to the `exception.*` and `session.*` attributes every crash
  /// has, read from the crashed run's report. Formats match the SDK's resource providers, so a
  /// crash reported by the same build carries the values its resource has.
  static func appCrashAttributes(of report: CrashSummary.Report) -> [String: AttributeValue] {
    var attributes: [String: AttributeValue] = [
      SemanticConventions.App.crashId.rawValue: .string(report.report.id)
    ]
    let system = report.system
    if let uuid = system?.appUUID {
      attributes[SemanticConventions.App.buildId.rawValue] = .string(uuid)
    }
    if let name = system?.systemName {
      attributes[SemanticConventions.Os.name.rawValue] = .string(name)
    }
    if let version = system?.systemVersion {
      attributes[SemanticConventions.Os.version.rawValue] = .string(threeComponentVersion(version))
    }
    if let version = serviceVersion(shortVersion: system?.cfBundleShortVersionString, build: system?.cfBundleVersion) {
      attributes[SemanticConventions.Service.version.rawValue] = .string(version)
    }
    return attributes
  }

  /// `27.0` as `27.0.0`, the form `OSResourceProvider` writes from `ProcessInfo`.
  private static func threeComponentVersion(_ version: String) -> String {
    var components = version.split(separator: ".").map(String.init)
    guard (1 ... 3).contains(components.count), components.allSatisfy({ Int($0) != nil }) else {
      return version
    }
    while components.count < 3 {
      components.append("0")
    }
    return components.joined(separator: ".")
  }

  /// `1.2 (34)`, the form `ApplicationResourceProvider` writes.
  private static func serviceVersion(shortVersion: String?, build: String?) -> String? {
    switch (shortVersion, build) {
    case let (version?, build?):
      return "\(version) (\(build))"
    case let (nil, build?):
      return build
    case let (version, nil):
      return version
    }
  }
}

#endif
