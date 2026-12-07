/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if !os(watchOS)

  #if os(iOS) && !targetEnvironment(macCatalyst)
    import CoreTelephony
  #endif
  import Foundation
  import Network
  @testable import NetworkStatus
  import OpenTelemetryApi
  @testable import OpenTelemetrySdk
  import XCTest

  final class NetworkConnectivityTests: XCTestCase {
    private let wifi = NetworkConnectionState(type: "wifi")
    private let lte = NetworkConnectionState(type: "cell", subtype: "lte", carrierName: "Carrier", carrierIcc: "us",
                                             carrierMcc: "310", carrierMnc: "260")
    private let offline = NetworkConnectionState(type: "unavailable")

    // MARK: - Connection type

    func testTheConnectionTypeIsTheInterfaceThePathUses() {
      let cases: [(NWPath.Status, [NWInterface.InterfaceType], String)] = [
        (.satisfied, [.wifi], "wifi"),
        (.satisfied, [.cellular], "cell"),
        (.satisfied, [.wiredEthernet], "wired"),
        (.satisfied, [.wifi, .cellular], "wifi"),
        (.satisfied, [.other], "unknown"),
        (.requiresConnection, [.wiredEthernet], "wired"),
        (.unsatisfied, [.wifi], "unavailable")
      ]
      for (status, uses, expected) in cases {
        XCTAssertEqual(NetworkMonitor.connectionType(status: status, usesInterfaceType: { uses.contains($0) }), expected,
                       "\(status) \(uses)")
      }
    }

    func testTheStateLeavesOutWhatIsUnknown() {
      XCTAssertEqual(wifi.attributes, ["network.connection.type": .string("wifi")])
      XCTAssertEqual(lte.attributes, [
        "network.connection.type": .string("cell"),
        "network.connection.subtype": .string("lte"),
        "network.carrier.name": .string("Carrier"),
        "network.carrier.icc": .string("us"),
        "network.carrier.mcc": .string("310"),
        "network.carrier.mnc": .string("260")
      ])
    }

    // MARK: - Changes

    func testTheFirstStateIsNotAChange() {
      let connectivity = NetworkConnectivity(monitor: nil)
      let changes = Changes()
      connectivity.addObserver(changes.record)

      connectivity.update(to: wifi, at: Date())

      XCTAssertEqual(connectivity.current(), wifi)
      XCTAssertTrue(changes.all.isEmpty)
    }

    func testAChangeReportsThePreviousAndTheNewState() {
      let connectivity = NetworkConnectivity(monitor: nil)
      let changes = Changes()
      connectivity.addObserver(changes.record)
      let time = Date(timeIntervalSince1970: 100)

      connectivity.update(to: wifi, at: Date())
      connectivity.update(to: wifi, at: Date())
      connectivity.update(to: offline, at: time)

      XCTAssertEqual(changes.all.map(\.0), [wifi])
      XCTAssertEqual(changes.all.map(\.1), [offline])
      XCTAssertEqual(changes.all.map(\.2), [time])
    }

    // MARK: - Spans and logs

    func testASpanCarriesTheConnection() throws {
      let connectivity = NetworkConnectivity(monitor: nil)
      connectivity.update(to: lte, at: Date())

      XCTAssertEqual(try attributes(of: span(connectivity)), lte.attributes)
    }

    func testASpanKeepsItsOwnValuesAndTheConnectionItStartedWith() throws {
      let connectivity = NetworkConnectivity(monitor: nil)
      connectivity.update(to: lte, at: Date())
      let span = span(connectivity) { $0.setAttribute(key: "network.connection.subtype", value: "nr") }
      connectivity.update(to: offline, at: Date())
      span.end()

      var expected = lte.attributes
      expected["network.connection.subtype"] = .string("nr")
      XCTAssertEqual(try attributes(of: span), expected)
    }

    func testASpanGetsNothingBeforeTheFirstPath() throws {
      XCTAssertEqual(try attributes(of: span(NetworkConnectivity(monitor: nil))), [:])
    }

    func testASpanWithoutRoomGetsNoneOfTheConnection() throws {
      let connectivity = NetworkConnectivity(monitor: nil)
      connectivity.update(to: lte, at: Date())
      let span = span(connectivity, limits: SpanLimits().settingAttributeCountLimit(7)) {
        $0.setAttribute(key: "a", value: .int(1))
        $0.setAttribute(key: "b", value: .int(2))
      }

      XCTAssertEqual(try attributes(of: span), ["a": .int(1), "b": .int(2)])
    }

    func testALogRecordCarriesTheConnectionAndKeepsItsOwnValues() {
      let connectivity = NetworkConnectivity(monitor: nil)
      connectivity.update(to: lte, at: Date())
      let exporter = InMemoryLogRecordExporter()
      let processor = NetworkConnectivityLogRecordProcessor(nextProcessor: SimpleLogRecordProcessor(logRecordExporter: exporter),
                                                            connectivity: connectivity)

      processor.onEmit(logRecord: record(["network.connection.type": .string("wifi")]))
      processor.onEmit(logRecord: record())

      var kept = lte.attributes
      kept["network.connection.type"] = .string("wifi")
      XCTAssertEqual(exporter.getFinishedLogRecords().map(\.attributes), [kept, lte.attributes])
    }

    func testALogRecordWithoutRoomGetsNoneOfTheConnection() {
      let connectivity = NetworkConnectivity(monitor: nil)
      connectivity.update(to: lte, at: Date())
      let exporter = InMemoryLogRecordExporter()
      let processor = NetworkConnectivityLogRecordProcessor(nextProcessor: SimpleLogRecordProcessor(logRecordExporter: exporter),
                                                            connectivity: connectivity,
                                                            logLimits: LogLimits(maxAttributeCount: 6))

      processor.onEmit(logRecord: record(["a": .int(1)]))

      XCTAssertEqual(exporter.getFinishedLogRecords().map(\.attributes), [["a": .int(1)]])
    }

    // MARK: - network.change

    func testAChangeEmitsAnEventWithTheNewAndThePreviousConnection() throws {
      let harness = EventHarness(burst: 5, interval: 10)
      let time = Date(timeIntervalSince1970: 100)

      harness.instrumentation.connectionDidChange(from: lte, to: wifi, at: time)

      let event = try XCTUnwrap(harness.events.first)
      XCTAssertEqual(harness.events.count, 1)
      XCTAssertEqual(event.eventName, "network.change")
      XCTAssertEqual(event.timestamp, time)
      XCTAssertEqual(event.instrumentationScopeInfo.name, "io.opentelemetry.network-status")
      XCTAssertEqual(event.attributes, [
        "network.connection.type": .string("wifi"),
        "network.connection.previous.type": .string("cell"),
        "network.connection.previous.subtype": .string("lte")
      ])
    }

    func testFlappingPastTheBurstReportsOnlyTheLatestStateWhenItsTurnComes() {
      let harness = EventHarness(burst: 2, interval: 10)
      let states = [offline, wifi, offline, wifi, offline]
      var previous = wifi
      for state in states {
        harness.instrumentation.connectionDidChange(from: previous, to: state, at: Date())
        previous = state
      }

      XCTAssertEqual(harness.events.count, 2)
      XCTAssertEqual(harness.scheduled.count, 1)
      XCTAssertEqual(try XCTUnwrap(harness.scheduled.first?.delay), 10, accuracy: 0.01)

      harness.advance(seconds: 10)
      harness.runScheduled()

      XCTAssertEqual(harness.events.count, 3)
      XCTAssertEqual(harness.events.last?.attributes["network.connection.type"], .string("unavailable"))
      XCTAssertEqual(harness.events.last?.attributes["network.connection.previous.type"], .string("wifi"))
    }

    func testFlappingBackToTheReportedStateReportsNothingMore() {
      let harness = EventHarness(burst: 1, interval: 10)
      harness.instrumentation.connectionDidChange(from: wifi, to: offline, at: Date())
      harness.instrumentation.connectionDidChange(from: offline, to: wifi, at: Date())
      harness.instrumentation.connectionDidChange(from: wifi, to: offline, at: Date())

      harness.advance(seconds: 10)
      harness.runScheduled()

      XCTAssertEqual(harness.events.map { $0.attributes["network.connection.type"] }, [.string("unavailable")])
    }

    func testEventsNeverPassTheBurstPlusOnePerInterval() {
      let harness = EventHarness(burst: 5, interval: 10)
      var previous = wifi
      for step in 0 ..< 300 {
        let next = step.isMultiple(of: 2) ? offline : wifi
        harness.instrumentation.connectionDidChange(from: previous, to: next, at: Date())
        previous = next
        harness.advance(seconds: 0.1)
        harness.runScheduled(dueBy: harness.time)
      }

      XCTAssertLessThanOrEqual(harness.events.count, 5 + 3)
      XCTAssertGreaterThanOrEqual(harness.events.count, 5 + 2)
    }

    #if os(iOS) && !targetEnvironment(macCatalyst)
      func testRadioTechnologiesMapToSemanticConventionSubtypes() {
        let cases: [(String, String?)] = [
          (CTRadioAccessTechnologyGPRS, "gprs"),
          (CTRadioAccessTechnologyEdge, "edge"),
          (CTRadioAccessTechnologyWCDMA, "umts"),
          (CTRadioAccessTechnologyHSDPA, "hsdpa"),
          (CTRadioAccessTechnologyHSUPA, "hsupa"),
          (CTRadioAccessTechnologyCDMA1x, "cdma2000_1xrtt"),
          (CTRadioAccessTechnologyCDMAEVDORev0, "evdo_0"),
          (CTRadioAccessTechnologyCDMAEVDORevA, "evdo_a"),
          (CTRadioAccessTechnologyCDMAEVDORevB, "evdo_b"),
          (CTRadioAccessTechnologyeHRPD, "ehrpd"),
          (CTRadioAccessTechnologyLTE, "lte"),
          (CTRadioAccessTechnologyNRNSA, "nrnsa"),
          (CTRadioAccessTechnologyNR, "nr"),
          ("CTRadioAccessTechnologyFuture", nil)
        ]
        for (technology, expected) in cases {
          XCTAssertEqual(NetworkStatus.connectionSubtype(radioAccessTechnology: technology), expected, technology)
        }
      }

      func testTheURLSessionInjectorKeepsTheProcessorsValues() throws {
        let connectivity = NetworkConnectivity(monitor: nil)
        connectivity.update(to: NetworkConnectionState(type: "wired"), at: Date())
        let injector = NetworkStatusInjector(netstat: NetworkStatus(with: MockNetworkMonitor(connection: .unavailable)))

        let processed = span(connectivity)
        injector.inject(span: processed)
        let unprocessed = span(NetworkConnectivity(monitor: nil))
        injector.inject(span: unprocessed)

        XCTAssertEqual(try attributes(of: processed), ["network.connection.type": .string("wired")])
        XCTAssertEqual(try attributes(of: unprocessed), ["network.connection.type": .string("unavailable")])
      }
    #endif

    // MARK: - Helpers

    private func span(_ connectivity: NetworkConnectivity,
                      limits: SpanLimits = SpanLimits(),
                      configure: (SpanBuilder) -> Void = { _ in }) -> Span {
      let builder = TracerProviderBuilder().with(spanLimits: limits)
        .add(spanProcessor: NetworkConnectivitySpanProcessor(connectivity: connectivity)).build()
        .get(instrumentationName: "test").spanBuilder(spanName: "span")
      configure(builder)
      return builder.startSpan()
    }

    private func attributes(of span: Span) throws -> [String: AttributeValue] {
      try XCTUnwrap(span as? ReadableSpan).getAttributes()
    }

    private func record(_ attributes: [String: AttributeValue] = [:]) -> ReadableLogRecord {
      ReadableLogRecord(resource: Resource(attributes: [:]),
                        instrumentationScopeInfo: InstrumentationScopeInfo(),
                        timestamp: Date(),
                        attributes: attributes)
    }
  }

  private final class Changes: @unchecked Sendable {
    private let lock = NSLock()
    private var changes: [(NetworkConnectionState, NetworkConnectionState, Date)] = []

    var all: [(NetworkConnectionState, NetworkConnectionState, Date)] {
      lock.withLock { changes }
    }

    func record(_ previous: NetworkConnectionState, _ current: NetworkConnectionState, _ time: Date) {
      lock.withLock { changes.append((previous, current, time)) }
    }
  }

  /// A `NetworkChangeInstrumentation` on a fake clock, whose scheduled work runs only when asked.
  private final class EventHarness: @unchecked Sendable {
    private let lock = NSLock()
    private let exporter = InMemoryLogRecordExporter()
    private var nanoseconds: UInt64 = 1_000_000_000
    private var pending: [(due: UInt64, delay: TimeInterval, work: @Sendable () -> Void)] = []
    var instrumentation: NetworkChangeInstrumentation!

    init(burst: Int, interval: TimeInterval) {
      let provider = LoggerProviderBuilder()
        .with(processors: [SimpleLogRecordProcessor(logRecordExporter: exporter)]).build()
      instrumentation = NetworkChangeInstrumentation(
        configuration: NetworkChangeConfig(burst: burst, interval: interval),
        loggerProvider: provider,
        now: { [unowned self] in lock.withLock { nanoseconds } },
        schedule: { [unowned self] delay, work in
          lock.withLock { pending.append((nanoseconds + UInt64(delay * 1e9), delay, work)) }
        }
      )
    }

    var events: [ReadableLogRecord] {
      exporter.getFinishedLogRecords()
    }

    var scheduled: [(due: UInt64, delay: TimeInterval, work: @Sendable () -> Void)] {
      lock.withLock { pending }
    }

    var time: UInt64 {
      lock.withLock { nanoseconds }
    }

    func advance(seconds: TimeInterval) {
      lock.withLock { nanoseconds += UInt64(seconds * 1e9) }
    }

    func runScheduled(dueBy deadline: UInt64 = .max) {
      let due: [@Sendable () -> Void] = lock.withLock {
        let ready = pending.filter { $0.due <= deadline }
        pending.removeAll { $0.due <= deadline }
        return ready.map(\.work)
      }
      due.forEach { $0() }
    }
  }

#endif
