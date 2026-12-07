/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if CrashReporting

import Foundation
import OpenTelemetryApi
import XCTest
@testable import Crash

final class CrashEventNameTests: XCTestCase {
  private func report(system: [String: Any]?) throws -> CrashSummary.Report {
    var raw: [String: Any] = [
      "report": ["id": "0CC96D1E-9950-44A3-9029-E893AF9723AB", "timestamp": 1_791_474_904_639_957, "type": "standard"],
      "crash": ["error": ["type": "signal", "signal": ["signal": 6, "name": "SIGABRT", "code": 0]]]
    ]
    raw["system"] = system
    return try JSONDecoder().decode(CrashSummary.Report.self, from: JSONSerialization.data(withJSONObject: raw))
  }

  func testDefaultKeepsDeviceCrash() {
    XCTAssertEqual(KSCrashInstrumentationConfig().crashEventName, .deviceCrash)
    XCTAssertEqual(CrashEventName.deviceCrash.rawValue, "device.crash")
    XCTAssertEqual(CrashEventName.appCrash.rawValue, "app.crash")
  }

  func testAppCrashDescribesTheRunThatCrashed() throws {
    let attributes = CrashEventName.appCrashAttributes(of: try report(system: [
      "app_uuid": "84CDDC91-C9CC-3423-9B58-5BE3EEFB7F46",
      "system_name": "iOS",
      "system_version": "27.0",
      "CFBundleShortVersionString": "1.4",
      "CFBundleVersion": "52"
    ]))
    XCTAssertEqual(attributes, [
      SemanticConventions.App.crashId.rawValue: .string("0CC96D1E-9950-44A3-9029-E893AF9723AB"),
      SemanticConventions.App.buildId.rawValue: .string("84CDDC91-C9CC-3423-9B58-5BE3EEFB7F46"),
      SemanticConventions.Os.name.rawValue: .string("iOS"),
      SemanticConventions.Os.version.rawValue: .string("27.0.0"),
      SemanticConventions.Service.version.rawValue: .string("1.4 (52)")
    ])
  }

  func testAppCrashLeavesFullAndUnparsableOSVersionsAlone() throws {
    for version in ["27.1.2", "27.0 beta"] {
      let attributes = CrashEventName.appCrashAttributes(of: try report(system: ["system_version": version]))
      XCTAssertEqual(attributes[SemanticConventions.Os.version.rawValue], .string(version))
    }
  }

  func testAppCrashServiceVersionFallsBackToTheBuild() throws {
    let attributes = CrashEventName.appCrashAttributes(of: try report(system: ["CFBundleVersion": "52"]))
    XCTAssertEqual(attributes[SemanticConventions.Service.version.rawValue], .string("52"))
  }

  func testAppCrashWithoutSystemInfoHasOnlyTheCrashId() throws {
    XCTAssertEqual(CrashEventName.appCrashAttributes(of: try report(system: nil)), [
      SemanticConventions.App.crashId.rawValue: .string("0CC96D1E-9950-44A3-9029-E893AF9723AB")
    ])
  }
}

#endif
