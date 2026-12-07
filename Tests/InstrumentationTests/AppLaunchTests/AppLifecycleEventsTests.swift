/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(Darwin) && ((canImport(UIKit) && !os(watchOS)) || canImport(AppKit))
  @testable import AppLaunchInstrumentationCore
  @testable import MincoreLaunchInstrumentation
  import Foundation
  import OpenTelemetryApi
  @testable import OpenTelemetrySdk
  import XCTest

  // Each test is part of MincoreLaunchInstrumentationTests, so it shares that suite's fakes and
  // resets.
  extension MincoreLaunchInstrumentationTests {
    static let willResignActive = Notification.Name("AppLifecycleEventsTests.willResignActive")
    static let willTerminate = Notification.Name("AppLifecycleEventsTests.willTerminate")

    /// Installs with the lifecycle notifications faked, and returns the exporter its events reach.
    func installRecordingLifecycleEvents(_ recordsLifecycleEvents: Bool) -> InMemoryLogRecordExporter {
      let exporter = InMemoryLogRecordExporter()
      let savedLoggerProvider = OpenTelemetry.instance.loggerProvider
      OpenTelemetry.registerLoggerProvider(loggerProvider: LoggerProviderBuilder()
        .with(processors: [SimpleLogRecordProcessor(logRecordExporter: exporter)])
        .build())
      addTeardownBlock { OpenTelemetry.registerLoggerProvider(loggerProvider: savedLoggerProvider) }

      var dependencies = makeDependencies(configuration: .init(recordsLifecycleEvents: recordsLifecycleEvents))
      dependencies.lifecycleStates = [
        .init(notification: willEnterForeground, value: "foreground"),
        .init(notification: didBecomeActive, value: "active"),
        .init(notification: Self.willResignActive, value: "inactive"),
        .init(notification: didEnterBackground, value: "background"),
        .init(notification: Self.willTerminate, value: "terminate"),
      ]
      MincoreLaunchInstrumentation.install(dependencies: dependencies)
      return exporter
    }

    func lifecycleEvents(_ exporter: InMemoryLogRecordExporter) -> [ReadableLogRecord] {
      exporter.getFinishedLogRecords().filter { $0.eventName == "device.app.lifecycle" }
    }

    func testLifecycleEventsAreOffByDefault() {
      XCTAssertFalse(AppLaunchInstrumentationConfiguration().recordsLifecycleEvents)
      let exporter = installRecordingLifecycleEvents(false)
      post(didBecomeActive)
      post(Self.willResignActive)
      post(didEnterBackground)

      XCTAssertTrue(lifecycleEvents(exporter).isEmpty)
    }

    func testEachTransitionEmitsOneEventWithItsStateAndTime() {
      let exporter = installRecordingLifecycleEvents(true)
      let transitions: [(Notification.Name, String)] = [
        (didBecomeActive, "active"),
        (Self.willResignActive, "inactive"),
        (didEnterBackground, "background"),
        (willEnterForeground, "foreground"),
        (didBecomeActive, "active"),
        (Self.willTerminate, "terminate"),
      ]
      for (offset, transition) in transitions.enumerated() {
        post(transition.0, at: Date(timeIntervalSince1970: 2_000 + Double(offset)))
      }

      let events = lifecycleEvents(exporter)
      XCTAssertEqual(events.map { $0.attributes["ios.app.state"] }, transitions.map { .string($0.1) })
      XCTAssertEqual(events.map(\.timestamp), transitions.indices.map { Date(timeIntervalSince1970: 2_000 + Double($0)) })
      XCTAssertEqual(Set(events.map(\.instrumentationScopeInfo.name)), ["io.opentelemetry.lifecycle"])
      XCTAssertEqual(events.map(\.attributes.count), Array(repeating: 1, count: transitions.count))
    }

    func testLifecycleEventsDoNotChangeTheSpans() {
      let exporter = installRecordingLifecycleEvents(true)
      post(didBecomeActive)
      firstFrameReader.displayFrame(at: firstFrame)

      XCTAssertEqual(lifecycleEvents(exporter).count, 1)
      XCTAssertEqual(rootSpans().map(\.name), ["app.start"])
      XCTAssertEqual(rootSpans().first?.endTime, firstFrame)
    }

    func testResetStopsLifecycleEvents() {
      let exporter = installRecordingLifecycleEvents(true)
      AppLaunchRuntime.reset()
      post(didBecomeActive)

      XCTAssertTrue(lifecycleEvents(exporter).isEmpty)
    }
  }
#endif
