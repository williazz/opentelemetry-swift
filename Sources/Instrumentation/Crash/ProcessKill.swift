/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if CrashReporting

import KSCrashReportModel

/// KSCrash's Termination monitor writes a report, on the next launch, for every run that ended
/// without a crash handler running, a clean exit or a system change such as an OS upgrade. Most
/// of those runs were killed, not crashed: swiped away in the app switcher, stopped by a debugger,
/// Instruments or `simctl`, or reclaimed by the OS while suspended in the background.
enum ProcessKill {
  /// Whether `report` is such a kill, which is not reported as a crash: a termination KSCrash
  /// could not explain, or a resource termination (memory, CPU, thermal, battery) while the user
  /// could not see the app. A resource termination while the app was in use, such as being
  /// killed for exceeding its memory limit on screen, is still reported.
  static func isProcessKill(_ report: CrashSummary.Report) -> Bool {
    let error = report.crash.error
    guard error.type == .termination else {
      return false
    }
    if error.terminationReason == .unexplained {
      return true
    }
    return report.system?.applicationStats?.userPerceptible != true
  }
}

#endif
