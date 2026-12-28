/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if CrashReporting

import Foundation
import XCTest
@testable import Crash

/// Reports here have the shape KSCrash 2.6's Termination monitor writes, after the Lifecycle
/// sidecar has added the previous run's `application_stats`.
final class ProcessKillTests: XCTestCase {
  private func report(error: [String: Any], userPerceptible: Bool?) throws -> CrashSummary.Report {
    var raw: [String: Any] = [
      "report": ["id": "5F0C2A8E-4C1B-4C3E-9E55-7F7A3A1B2C3D", "timestamp": 1_796_660_000_000_000, "type": "standard", "monitor_id": "Termination"],
      "crash": ["error": error]
    ]
    if let userPerceptible {
      raw["system"] = ["application_stats": ["user_perceptible": userPerceptible, "application_in_foreground": userPerceptible]]
    }
    return try JSONDecoder().decode(CrashSummary.Report.self, from: JSONSerialization.data(withJSONObject: raw))
  }

  private func termination(_ reason: String) -> [String: Any] {
    [
      "type": "termination",
      "termination_reason": reason,
      "is_fatal": true,
      "is_clean_exit": false,
      "signal": ["signal": 9, "name": "SIGKILL", "code": 0]
    ]
  }

  func testUnexplainedTerminationIsAKillInTheForeground() throws {
    XCTAssertTrue(ProcessKill.isProcessKill(try report(error: termination("unexplained"), userPerceptible: true)))
  }

  func testUnexplainedTerminationIsAKillInTheBackground() throws {
    XCTAssertTrue(ProcessKill.isProcessKill(try report(error: termination("unexplained"), userPerceptible: false)))
  }

  func testResourceTerminationInTheBackgroundIsAKill() throws {
    for reason in ["memory_limit", "memory_pressure", "cpu", "thermal", "low_battery"] {
      XCTAssertTrue(ProcessKill.isProcessKill(try report(error: termination(reason), userPerceptible: false)), reason)
    }
  }

  func testResourceTerminationWithoutAppStateIsAKill() throws {
    XCTAssertTrue(ProcessKill.isProcessKill(try report(error: termination("memory_limit"), userPerceptible: nil)))
  }

  func testResourceTerminationWhileTheUserSawTheAppIsReported() throws {
    for reason in ["memory_limit", "memory_pressure", "cpu", "thermal", "low_battery"] {
      XCTAssertFalse(ProcessKill.isProcessKill(try report(error: termination(reason), userPerceptible: true)), reason)
    }
  }

  func testCrashIsReportedWhateverTheAppState() throws {
    let signal: [String: Any] = ["type": "signal", "signal": ["signal": 6, "name": "SIGABRT", "code": 0]]
    XCTAssertFalse(ProcessKill.isProcessKill(try report(error: signal, userPerceptible: false)))
    XCTAssertFalse(ProcessKill.isProcessKill(try report(error: signal, userPerceptible: true)))
  }

  func testHangTerminationIsReported() throws {
    let hang: [String: Any] = ["type": "hang", "signal": ["signal": 9, "name": "SIGKILL", "code": 0]]
    XCTAssertFalse(ProcessKill.isProcessKill(try report(error: hang, userPerceptible: false)))
  }
}

#endif
