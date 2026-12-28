/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(Darwin) && ((canImport(UIKit) && !os(watchOS)) || canImport(AppKit))
  @testable import AppLaunchInstrumentationCore
  @testable import MincoreLaunchInstrumentation
  import Foundation
  import OpenTelemetryApi
  import OpenTelemetrySdk
  import XCTest

  // Part of MincoreLaunchInstrumentationTests, so these share its fakes. The fake event queue
  // stands in for the main thread finishing the event UIKit committed the first frame in.
  extension MincoreLaunchInstrumentationTests {
    var firstCommit: AppLaunchInstrumentationConfiguration { .init(firstFrame: .firstCommit) }

    /// Launches, then leaves the foreground, as every resume test starts.
    func launchAndEnterBackground(configuration: AppLaunchInstrumentationConfiguration,
                                  useFirstFrameReader: Bool = true) {
      install(useFirstFrameReader: useFirstFrameReader, configuration: configuration)
      post(didBecomeActive)
      firstFrameReader.displayFrame(at: firstFrame)
      eventQueue.finishCurrentEvent()
      post(didEnterBackground, at: Date(timeIntervalSince1970: 1_500))
    }

    func testDefaultFirstFrameIsAfterActivation() {
      XCTAssertEqual(AppLaunchInstrumentationConfiguration().firstFrame, .afterActivation)
    }

    func testFirstCommitResumeEndsWhenTheForegroundEventFinishes() {
      launchAndEnterBackground(configuration: firstCommit)
      let enteredForeground = Date(timeIntervalSince1970: 2_000)
      let committed = Date(timeIntervalSince1970: 2_000.015)

      post(willEnterForeground, at: enteredForeground)
      clock.now = committed
      eventQueue.finishCurrentEvent()
      post(didBecomeActive, at: Date(timeIntervalSince1970: 2_000.42))
      firstFrameReader.displayFrame(at: Date(timeIntervalSince1970: 2_000.44))

      let resume = rootSpans().last
      XCTAssertEqual(resume?.name, "app.resume")
      XCTAssertEqual(resume?.startTime, enteredForeground)
      XCTAssertEqual(resume?.endTime, committed)
    }

    func testFirstCommitResumeIsRecordedOnlyOnceTheAppBecomesActive() {
      launchAndEnterBackground(configuration: firstCommit)

      post(willEnterForeground, at: Date(timeIntervalSince1970: 2_000))
      eventQueue.finishCurrentEvent()

      XCTAssertEqual(rootSpans().map(\.name), ["app.start"])
    }

    func testFirstCommitResumeActiveInTheForegroundEventWaitsForItToFinish() {
      launchAndEnterBackground(configuration: firstCommit)
      let committed = Date(timeIntervalSince1970: 2_000.02)

      post(willEnterForeground, at: Date(timeIntervalSince1970: 2_000))
      post(didBecomeActive, at: Date(timeIntervalSince1970: 2_000.01))
      XCTAssertEqual(rootSpans().count, 1)
      clock.now = committed
      eventQueue.finishCurrentEvent()

      XCTAssertEqual(rootSpans().last?.endTime, committed)
    }

    func testFirstCommitIsTakenAgainAfterTheAppLeavesTheForeground() {
      launchAndEnterBackground(configuration: firstCommit)
      let committedAgain = Date(timeIntervalSince1970: 3_000.02)

      post(willEnterForeground, at: Date(timeIntervalSince1970: 2_000))
      clock.now = Date(timeIntervalSince1970: 2_000.02)
      eventQueue.finishCurrentEvent()
      post(didEnterBackground, at: Date(timeIntervalSince1970: 2_000.1))
      post(willEnterForeground, at: Date(timeIntervalSince1970: 3_000))
      clock.now = committedAgain
      eventQueue.finishCurrentEvent()
      post(didBecomeActive, at: Date(timeIntervalSince1970: 3_000.4))

      let spans = rootSpans()
      XCTAssertEqual(spans.map { startType($0) }, [.string("cold"), .string("resume")])
      XCTAssertEqual(spans.last?.endTime, committedAgain)
    }

    func testFirstCommitResumeWithoutFirstFrameReaderEndsWhenAppBecomesActive() {
      launchAndEnterBackground(configuration: firstCommit, useFirstFrameReader: false)
      let becameActiveAgain = Date(timeIntervalSince1970: 2_000.4)

      post(willEnterForeground, at: Date(timeIntervalSince1970: 2_000))
      eventQueue.finishCurrentEvent()
      post(didBecomeActive, at: becameActiveAgain)

      XCTAssertEqual(rootSpans().last?.endTime, becameActiveAgain)
    }

    func testAfterActivationResumeStillEndsAfterBecomingActive() {
      launchAndEnterBackground(configuration: .init())
      let resumedFrame = Date(timeIntervalSince1970: 2_000.44)

      post(willEnterForeground, at: Date(timeIntervalSince1970: 2_000))
      clock.now = Date(timeIntervalSince1970: 2_000.015)
      eventQueue.finishCurrentEvent()
      post(didBecomeActive, at: Date(timeIntervalSince1970: 2_000.42))
      firstFrameReader.displayFrame(at: resumedFrame)

      XCTAssertEqual(rootSpans().last?.endTime, resumedFrame)
    }
  }

  extension MincoreLaunchInstrumentationTests {
    func testFirstCommitLaunchEndsWhenTheForegroundEventFinishes() {
      install(configuration: firstCommit)
      let committed = Date(timeIntervalSince1970: 1_002.45)

      post(didFinishLaunching, at: Date(timeIntervalSince1970: 1_002.3))
      post(willEnterForeground, at: Date(timeIntervalSince1970: 1_002.35))
      clock.now = committed
      eventQueue.finishCurrentEvent()
      post(didBecomeActive, at: Date(timeIntervalSince1970: 1_002.5))
      firstFrameReader.displayFrame(at: Date(timeIntervalSince1970: 1_002.52))

      let launch = rootSpans().first
      XCTAssertEqual(launch?.name, "app.start")
      XCTAssertEqual(launch?.startTime, processStart)
      XCTAssertEqual(launch?.endTime, committed)
      XCTAssertEqual(firstFrameReader.readCount, 0)
    }

    func testFirstCommitLaunchWithoutScenesEndsWhenLaunchingFinishes() {
      install(configuration: firstCommit)
      let committed = Date(timeIntervalSince1970: 1_002.4)

      post(didFinishLaunching, at: Date(timeIntervalSince1970: 1_002.3))
      clock.now = committed
      eventQueue.finishCurrentEvent()
      post(didBecomeActive, at: Date(timeIntervalSince1970: 1_002.5))

      XCTAssertEqual(rootSpans().first?.endTime, committed)
    }

    func testFirstCommitLaunchTakesTheFrameOfTheLatestForegroundEvent() {
      install(configuration: firstCommit)
      let committed = Date(timeIntervalSince1970: 1_002.45)

      post(didFinishLaunching, at: Date(timeIntervalSince1970: 1_002.3))
      clock.now = Date(timeIntervalSince1970: 1_002.31)
      eventQueue.finishCurrentEvent()
      post(willEnterForeground, at: Date(timeIntervalSince1970: 1_002.35))
      clock.now = committed
      eventQueue.finishCurrentEvent()
      post(didBecomeActive, at: Date(timeIntervalSince1970: 1_002.5))

      XCTAssertEqual(rootSpans().first?.endTime, committed)
    }

    func testFirstCommitLaunchInstalledLateEndsWhenTheActivationEventFinishes() {
      install(configuration: firstCommit)
      let committed = Date(timeIntervalSince1970: 1_002.55)

      post(didBecomeActive, at: Date(timeIntervalSince1970: 1_002.5))
      XCTAssertTrue(rootSpans().isEmpty)
      clock.now = committed
      eventQueue.finishCurrentEvent()

      XCTAssertEqual(rootSpans().first?.endTime, committed)
    }

    func testFirstCommitLaunchLeftBeforeItsCommitIsAbandoned() {
      install(configuration: firstCommit)
      let left = Date(timeIntervalSince1970: 1_002.52)

      post(willEnterForeground, at: Date(timeIntervalSince1970: 1_002.35))
      post(didBecomeActive, at: Date(timeIntervalSince1970: 1_002.5))
      post(didEnterBackground, at: left)
      eventQueue.finishCurrentEvent()

      let launch = rootSpans().first
      XCTAssertEqual(launch?.endTime, left)
      XCTAssertEqual(launch?.attributes["app.start.outcome"], .string("abandoned"))
    }

    func testAfterActivationLaunchStillEndsAtTheFrameAfterBecomingActive() {
      install()

      post(didFinishLaunching, at: Date(timeIntervalSince1970: 1_002.3))
      post(willEnterForeground, at: Date(timeIntervalSince1970: 1_002.35))
      clock.now = Date(timeIntervalSince1970: 1_002.45)
      eventQueue.finishCurrentEvent()
      post(didBecomeActive, at: becameActive)
      firstFrameReader.displayFrame(at: firstFrame)

      XCTAssertEqual(rootSpans().first?.endTime, firstFrame)
    }
  }
#endif
