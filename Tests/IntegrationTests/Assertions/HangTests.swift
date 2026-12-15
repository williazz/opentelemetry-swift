/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import XCTest

// The hang launch blocks the main thread for `Scenario.hangDuration`, which the AppHang
// instrumentation must report as one `device.hang` span carrying the main thread's stack trace,
// captured while the thread was still blocked.
final class HangTests: XCTestCase {
  private static let scope = "io.opentelemetry.apphang"
  private static let spanName = "device.hang"
  private static let exceptionTypeKey = "exception.type"
  private static let exceptionMessageKey = "exception.message"
  private static let exceptionStacktraceKey = "exception.stacktrace"
  private static let sessionIdKey = "session.id"

  /// Only the deliberate hang, not the shorter ones a launch produces on the way to it.
  private func deliberateHangs() -> [ExportedSpan] {
    OTLPOutput.launch(.hang).spans.filter {
      $0.scope.name == Self.scope
        && $0.span.name == Self.spanName
        && duration(of: $0) >= Scenario.hangDuration * 0.9
    }
  }

  private func duration(of span: ExportedSpan) -> TimeInterval {
    TimeInterval(span.span.endTimeUnixNano - span.span.startTimeUnixNano) / 1_000_000_000
  }

  func testTheHangIsReportedAsOneSpan() throws {
    let hangs = deliberateHangs()
    XCTAssertEqual(hangs.count, 1, "expected exactly one span for a single blocked main thread")

    let hang = try XCTUnwrap(hangs.first)
    XCTAssertEqual(hang.span.kind, .internal)
    XCTAssertTrue(hang.span.parentSpanID.isEmpty, "a hang belongs to no operation")
    XCTAssertEqual(hang.span.attributes.string(Self.exceptionTypeKey), "hang")
  }

  func testTheSpanLastsAsLongAsTheMainThreadWasBlocked() throws {
    let hang = try XCTUnwrap(deliberateHangs().first)

    // The run loop pass holds the sleep and the work around it, so the span is at least as long
    // as the sleep and not much longer.
    XCTAssertGreaterThanOrEqual(duration(of: hang), Scenario.hangDuration * 0.9)
    XCTAssertLessThan(duration(of: hang), Scenario.hangDuration + 1)
  }

  func testTheHangCarriesTheMainThreadsLiveStackTrace() throws {
    let hang = try XCTUnwrap(deliberateHangs().first)
    let stacktrace = try XCTUnwrap(hang.span.attributes.string(Self.exceptionStacktraceKey))

    XCTAssertTrue(stacktrace.contains("Thread 0:"), stacktrace)
    XCTAssertTrue(stacktrace.contains("Binary Images:"), stacktrace)
    // The main thread was asleep in the kernel, which only a trace taken during the hang shows.
    XCTAssertTrue(stacktrace.contains("libsystem_kernel.dylib"), stacktrace)
    // The frames run through the app's own binary, so the hang is attributable.
    XCTAssertTrue(stacktrace.contains("HackerNewsDemo"), stacktrace)

    let message = try XCTUnwrap(hang.span.attributes.string(Self.exceptionMessageKey))
    XCTAssertTrue(message.hasPrefix("Hang detected at "), message)
    XCTAssertFalse(message.contains("unknown location"), message)
  }

  func testTheHangIsAttributedToTheSessionItHappenedIn() throws {
    let hang = try XCTUnwrap(deliberateHangs().first)
    let probe = try XCTUnwrap(OTLPOutput.launch(.hang).spans.first {
      $0.span.name == Scenario.probeSpanName
    }, "no probe span from the hang launch")

    let session = try XCTUnwrap(probe.span.attributes.string(Self.sessionIdKey))
    XCTAssertEqual(hang.span.attributes.string(Self.sessionIdKey), session)
  }

  // MARK: - ANR

  private static let anrEventName = "device.anr"
  private static let uidKey = "log.record.uid"

  private func anrs(_ launch: Scenario.Launch) -> [ExportedLog] {
    OTLPOutput.launch(launch).logs.filter {
      $0.scope.name == Self.scope && $0.record.eventName == Self.anrEventName
    }
  }

  private func probe(_ launch: Scenario.Launch) throws -> ExportedSpan {
    try XCTUnwrap(OTLPOutput.launch(launch).spans.first {
      $0.span.name == Scenario.probeSpanName && $0.span.attributes.string(Scenario.launchAttributeKey) == launch.rawValue
    }, "no probe span from the \(launch.rawValue) launch")
  }

  func testTheANRIsReportedWhileTheMainThreadIsBlocked() throws {
    let reported = anrs(.anr)
    XCTAssertEqual(reported.count, 1, "expected exactly one ANR for a main thread that never recovers")

    let anr = try XCTUnwrap(reported.first)
    XCTAssertEqual(anr.record.attributes.string(Self.exceptionTypeKey), "anr")
    XCTAssertFalse(anr.record.attributes.string(Self.uidKey)?.isEmpty ?? true, "missing \(Self.uidKey)")
    let stacktrace = try XCTUnwrap(anr.record.attributes.string(Self.exceptionStacktraceKey))
    XCTAssertTrue(stacktrace.contains("Thread 0:"), stacktrace)
    XCTAssertTrue(stacktrace.contains("libsystem_kernel.dylib"), stacktrace)
    XCTAssertTrue(stacktrace.contains("HackerNewsDemo"), stacktrace)
    XCTAssertEqual(anr.record.attributes.string(Self.sessionIdKey),
                   try probe(.anr).span.attributes.string(Self.sessionIdKey))
  }

  func testTheANRIsNotReportedAgainAsAHang() {
    let hangs = OTLPOutput.launch(.anr).spans.filter {
      $0.scope.name == Self.scope && $0.span.name == Self.spanName && duration(of: $0) >= 5
    }
    XCTAssertTrue(hangs.isEmpty, "a hang reported as an ANR is not also a device.hang")
  }

  func testTheNextLaunchReportsTheStoredANRAsTheSameRecord() throws {
    let live = try XCTUnwrap(anrs(.anr).first)
    let replayed = anrs(.anrReport)
    XCTAssertEqual(replayed.count, 1, "expected the stored ANR to be reported once by the next launch")

    let anr = try XCTUnwrap(replayed.first)
    XCTAssertEqual(anr.record.attributes.string(Self.uidKey), live.record.attributes.string(Self.uidKey))
    XCTAssertEqual(anr.record.timeUnixNano, live.record.timeUnixNano)
    XCTAssertEqual(anr.record.attributes.string(Self.exceptionStacktraceKey),
                   live.record.attributes.string(Self.exceptionStacktraceKey))

    let hungSession = try XCTUnwrap(probe(.anr).span.attributes.string(Self.sessionIdKey))
    XCTAssertNotEqual(hungSession, try probe(.anrReport).span.attributes.string(Self.sessionIdKey),
                      "the ANR must be reported from a different session to prove its session was kept")
    XCTAssertEqual(anr.record.attributes.string(Self.sessionIdKey), hungSession)
  }

  // MARK: - Jitter

  private static let jitterEventName = "device.jitter"

  private func jitters(_ launch: Scenario.Launch) -> [ExportedLog] {
    OTLPOutput.launch(launch).logs.filter {
      $0.scope.name == Self.scope && $0.record.eventName == Self.jitterEventName
    }
  }

  func testShortPassesAreReportedAsJitter() throws {
    let probe = try probe(.jitter)
    let during = jitters(.jitter).filter {
      (probe.span.startTimeUnixNano ... probe.span.endTimeUnixNano).contains($0.record.timeUnixNano)
    }
    XCTAssertFalse(during.isEmpty, "expected a device.jitter for 2 s of 60% busy main thread")

    for jitter in during {
      let attributes = jitter.record.attributes
      XCTAssertEqual(attributes.double("device.jitter.busy_rate_threshold"), 0.5)
      XCTAssertEqual(attributes.double("device.jitter.period"), 1)
      XCTAssertEqual(attributes.double("device.jitter.hitch_time_ratio_threshold"), 0.05)
      XCTAssertGreaterThan(try XCTUnwrap(attributes.int("device.jitter.pass_count")), 0)
      let busyTime = try XCTUnwrap(attributes.double("device.jitter.busy_time"))
      let hitchTime = try XCTUnwrap(attributes.double("device.jitter.hitch_time"), "the demo counts hitches")
      XCTAssertNotNil(attributes.int("device.jitter.hitch_count"), "the demo counts hitches")
      XCTAssertTrue(busyTime >= 0.5 || hitchTime >= 0.05, "busy \(busyTime) s, hitches \(hitchTime) s: neither threshold")
      XCTAssertEqual(attributes.string(Self.sessionIdKey), probe.span.attributes.string(Self.sessionIdKey))
    }
  }

  func testShortPassesAreNotHangs() {
    let hangs = OTLPOutput.launch(.jitter).spans.filter { $0.scope.name == Self.scope && $0.span.name == Self.spanName }
    XCTAssertTrue(hangs.isEmpty, "a 60 ms pass is not a device.hang")
  }

  // MARK: - Every other launch

  /// The finite hangs the launches are known to produce, as "<launch> | <first frame in the app's
  /// binary>". The demo app links the SDK statically, so that frame is in the app or the SDK.
  private static let baselineHangs: Set<String> = [
    // UIKit's first push onto a SwiftUI navigation stack loads a feature flag from disk under the
    // screen instrumentation's push hook, which only calls through.
    "screen-navigation | closure #1 @Swift.MainActor () -> () in (extension in ScreenInstrumentation):"
      + "__C.UINavigationController.otelTracePushViewController(_: __C.UIViewController, animated: Swift.Bool) -> ()"
  ]

  /// First app frames of a hang spent in system frameworks alone, such as a slow simulator
  /// rasterizing glyphs or laying out a pushed screen: the app's only frame is its entry point, or
  /// the unwinder stopped before reaching the app. Such a hang says nothing about the app or SDK.
  private static let frameworkOnlyFrames: Set<String> = [
    "static (extension in UIKit):__C.UIApplicationDelegate.main() -> ()",
    "no frame in the app"
  ]

  func testNoOtherLaunchReportsJitter() {
    for launch in Scenario.Launch.allCases where launch != .jitter {
      XCTAssertTrue(jitters(launch).isEmpty, "the \(launch.rawValue) launch reported jitter")
    }
  }

  func testNoOtherLaunchReportsAnANR() {
    for launch in Scenario.Launch.allCases where launch != .anr && launch != .anrReport {
      XCTAssertTrue(anrs(launch).isEmpty, "the \(launch.rawValue) launch reported an ANR")
    }
  }

  func testEveryOtherHangIsInTheBaseline() {
    let deliberate = Set(deliberateHangs().map(\.span.spanID))
    let unexpected = Scenario.Launch.allCases
      .flatMap { launch in
        OTLPOutput.launch(launch).spans
          .filter { $0.scope.name == Self.scope && $0.span.name == Self.spanName && !deliberate.contains($0.span.spanID) }
          .map { Self.firstAppFrame(in: $0.span.attributes.string(Self.exceptionStacktraceKey) ?? "") }
          .filter { !Self.frameworkOnlyFrames.contains($0) }
          .map { "\(launch.rawValue) | \($0)" }
      }
      .filter { !Self.baselineHangs.contains($0) }
    XCTAssertTrue(unexpected.isEmpty, "hangs outside the baseline:\n" + Set(unexpected).sorted().joined(separator: "\n"))
  }

  /// The symbol of the first frame in the app's binary, without its offset, which is stable
  /// across builds where an address is not. The demo reports hangs with symbol names on.
  private static func firstAppFrame(in stacktrace: String) -> String {
    let frame = stacktrace.split(separator: "\n").first { line in
      line.split(separator: " ", omittingEmptySubsequences: true).dropFirst().first?.hasPrefix("HackerNewsDemo") == true
    }
    guard let frame, let open = frame.firstIndex(of: "("), let plus = frame.range(of: " + ", options: .backwards),
          open < plus.lowerBound else {
      return "no frame in the app"
    }
    return String(frame[frame.index(after: open) ..< plus.lowerBound])
  }
}
