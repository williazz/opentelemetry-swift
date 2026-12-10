/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif
import OpenTelemetryApi
import OpenTelemetryProtocolExporterCommon
@testable import OpenTelemetryProtocolExporterHttp
@testable import OpenTelemetrySdk
import XCTest

/// Answers each request with the next scripted outcome, mapping status codes through
/// `httpClientResult(for:)` the way `BaseHTTPClient` does.
private final class ScriptedHTTPClient: HTTPClient, @unchecked Sendable {
  enum Outcome {
    case status(Int, headers: [String: String] = [:])
    case error(Error)
  }

  private let lock = NSLock()
  private var outcomes: [Outcome]
  private var requests: [URLRequest] = []

  init(_ outcomes: [Outcome]) {
    self.outcomes = outcomes
  }

  var sentRequests: [URLRequest] {
    lock.lock()
    defer { lock.unlock() }
    return requests
  }

  private func next(for request: URLRequest) -> Result<HTTPURLResponse, Error> {
    lock.lock()
    requests.append(request)
    let outcome = outcomes.isEmpty ? .status(200) : outcomes.removeFirst()
    lock.unlock()
    switch outcome {
    case let .status(code, headers):
      let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers)!
      return httpClientResult(for: (nil, response, nil))
    case let .error(error):
      return .failure(error)
    }
  }

  func send(request: URLRequest, completion: @escaping (Result<HTTPURLResponse, Error>) -> Void) {
    completion(next(for: request))
  }

  func send(request: URLRequest) async throws -> HTTPURLResponse {
    try next(for: request).get()
  }
}

/// A clock that only moves when the retry loop sleeps.
private final class FakeRetryClock: @unchecked Sendable {
  private let lock = NSLock()
  private var current: TimeInterval = 0
  private var recordedSleeps: [TimeInterval] = []
  let jitter: Double

  init(jitter: Double = 1) {
    self.jitter = jitter
  }

  var sleeps: [TimeInterval] {
    lock.lock()
    defer { lock.unlock() }
    return recordedSleeps
  }

  var environment: OtlpHttpRetryEnvironment {
    OtlpHttpRetryEnvironment(
      now: { [self] in
        lock.lock()
        defer { lock.unlock() }
        return current
      },
      sleep: { [self] delay in
        lock.lock()
        current += delay
        recordedSleeps.append(delay)
        lock.unlock()
      },
      jitter: { [jitter] in jitter }
    )
  }
}

private struct UnclassifiedError: Error {}

private func spanData() -> SpanData {
  SpanData(traceId: TraceId.random(),
           spanId: SpanId.random(),
           traceFlags: TraceFlags(),
           traceState: TraceState(),
           resource: Resource(),
           instrumentationScope: InstrumentationScopeInfo(),
           name: "span",
           kind: .internal,
           startTime: Date(),
           endTime: Date(),
           hasRemoteParent: false)
}

private func makeTraceExporter(_ client: ScriptedHTTPClient,
                               clock: FakeRetryClock,
                               retryPolicy: OtlpRetryPolicy? = .default,
                               timeout: TimeInterval = 30,
                               maxPendingSignals: Int = 2048) -> (OtlpHttpTraceExporter, OtlpHttpExporterBase<SpanData>) {
  let base = OtlpHttpExporterBase<SpanData>(endpoint: defaultOltpHttpTracesEndpoint(),
                                            config: OtlpConfiguration(timeout: timeout, retryPolicy: retryPolicy),
                                            httpClient: client,
                                            envVarHeaders: nil,
                                            maxPendingSignals: maxPendingSignals,
                                            retryEnvironment: clock.environment)
  return (OtlpHttpTraceExporter(base: base), base)
}

final class OtlpRetryPolicyTests: XCTestCase {
  func testBackoffGrowsByMultiplierUntilCapped() {
    let policy = OtlpRetryPolicy.default
    let delays = (1 ... 6).map { policy.backoff(afterAttempt: $0, jitter: 1) }
    XCTAssertEqual(delays, [1, 1.5, 2.25, 3.375, 5, 5])
  }

  func testJitterScalesCappedBackoff() {
    let policy = OtlpRetryPolicy.default
    XCTAssertEqual(policy.backoff(afterAttempt: 1, jitter: 0.8), 0.8, accuracy: 1e-9)
    XCTAssertEqual(policy.backoff(afterAttempt: 6, jitter: 1.2), 6, accuracy: 1e-9)
  }

  func testInvalidValuesAreClampedToUsableOnes() {
    let policy = OtlpRetryPolicy(maxAttempts: 0, initialBackoff: -1, maxBackoff: -5, backoffMultiplier: 0.5)
    XCTAssertEqual(policy.maxAttempts, 1)
    XCTAssertEqual(policy.initialBackoff, 0)
    XCTAssertEqual(policy.maxBackoff, 0)
    XCTAssertEqual(policy.backoffMultiplier, 1)
  }
}

final class OtlpHttpExporterRetryTests: XCTestCase {
  func testRetryableStatusIsRetriedWithJitteredBackoffUntilSuccess() {
    let client = ScriptedHTTPClient([.status(503), .status(502), .status(200)])
    let clock = FakeRetryClock(jitter: 1.2)
    let (exporter, base) = makeTraceExporter(client, clock: clock)

    XCTAssertEqual(exporter.export(spans: [spanData()]), .success)
    XCTAssertEqual(client.sentRequests.count, 3)
    XCTAssertEqual(clock.sleeps, [1.2, 1.5 * 1.2])
    XCTAssertTrue(base.snapshotPending().isEmpty)
  }

  func testEveryRetryableStatusCodeIsRetried() {
    for code in [429, 502, 503, 504] {
      let client = ScriptedHTTPClient([.status(code), .status(200)])
      let (exporter, _) = makeTraceExporter(client, clock: FakeRetryClock())
      XCTAssertEqual(exporter.export(spans: [spanData()]), .success, "status \(code)")
      XCTAssertEqual(client.sentRequests.count, 2, "status \(code)")
    }
  }

  func testTransientConnectionErrorIsRetried() {
    let client = ScriptedHTTPClient([.error(URLError(.cannotConnectToHost)), .status(200)])
    let (exporter, _) = makeTraceExporter(client, clock: FakeRetryClock())

    XCTAssertEqual(exporter.export(spans: [spanData()]), .success)
    XCTAssertEqual(client.sentRequests.count, 2)
  }

  func testRetryAfterSecondsReplacesBackoff() {
    let client = ScriptedHTTPClient([.status(429, headers: ["Retry-After": "3"]), .status(200)])
    let clock = FakeRetryClock(jitter: 0.8)
    let (exporter, _) = makeTraceExporter(client, clock: clock)

    XCTAssertEqual(exporter.export(spans: [spanData()]), .success)
    XCTAssertEqual(clock.sleeps, [3])
  }

  func testRetryAfterHTTPDateIsParsedRelativeToNow() throws {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let response = try XCTUnwrap(HTTPURLResponse(url: defaultOltpHttpTracesEndpoint(),
                                                 statusCode: 503,
                                                 httpVersion: "HTTP/1.1",
                                                 headerFields: ["Retry-After": "Tue, 14 Nov 2023 22:13:40 GMT"]))
    let delay = try XCTUnwrap(OtlpHttpExporterBase<SpanData>.retryAfter(response, now: now))
    XCTAssertEqual(delay, 20, accuracy: 1e-6)
  }

  func testMalformedRetryAfterFallsBackToBackoff() {
    let client = ScriptedHTTPClient([.status(503, headers: ["Retry-After": "soon"]), .status(200)])
    let clock = FakeRetryClock()
    let (exporter, _) = makeTraceExporter(client, clock: clock)

    XCTAssertEqual(exporter.export(spans: [spanData()]), .success)
    XCTAssertEqual(clock.sleeps, [1])
  }

  func testNonRetryableStatusFailsWithoutRetryAndIsNotRequeued() {
    for code in [400, 401, 413, 500] {
      let client = ScriptedHTTPClient([.status(code)])
      let clock = FakeRetryClock()
      let (exporter, base) = makeTraceExporter(client, clock: clock)

      XCTAssertEqual(exporter.export(spans: [spanData()]), .failure, "status \(code)")
      XCTAssertEqual(client.sentRequests.count, 1, "status \(code)")
      XCTAssertTrue(clock.sleeps.isEmpty, "status \(code)")
      XCTAssertTrue(base.snapshotPending().isEmpty, "status \(code)")
    }
  }

  func testRejectedBatchDoesNotPoisonLaterExports() {
    let client = ScriptedHTTPClient([.status(400), .status(200)])
    let (exporter, _) = makeTraceExporter(client, clock: FakeRetryClock())

    XCTAssertEqual(exporter.export(spans: [spanData()]), .failure)
    XCTAssertEqual(exporter.export(spans: [spanData()]), .success)
  }

  func testUnclassifiedErrorIsNotRetriedButIsRequeued() {
    let client = ScriptedHTTPClient([.error(UnclassifiedError())])
    let clock = FakeRetryClock()
    let (exporter, base) = makeTraceExporter(client, clock: clock)

    XCTAssertEqual(exporter.export(spans: [spanData()]), .failure)
    XCTAssertEqual(client.sentRequests.count, 1)
    XCTAssertEqual(base.snapshotPending().count, 1)
  }

  func testExhaustedAttemptsFailAndRequeue() {
    let client = ScriptedHTTPClient(Array(repeating: .status(503), count: 10))
    let clock = FakeRetryClock()
    let (exporter, base) = makeTraceExporter(client, clock: clock)

    XCTAssertEqual(exporter.export(spans: [spanData()]), .failure)
    XCTAssertEqual(client.sentRequests.count, 5)
    XCTAssertEqual(clock.sleeps, [1, 1.5, 2.25, 3.375])
    XCTAssertEqual(base.snapshotPending().count, 1)
  }

  func testNilRetryPolicyMakesOneAttempt() {
    let client = ScriptedHTTPClient([.status(503), .status(200)])
    let (exporter, base) = makeTraceExporter(client, clock: FakeRetryClock(), retryPolicy: nil)

    XCTAssertEqual(exporter.export(spans: [spanData()]), .failure)
    XCTAssertEqual(client.sentRequests.count, 1)
    XCTAssertEqual(base.snapshotPending().count, 1)
  }

  func testRetryThatWouldOutliveTheTimeoutIsNotMade() {
    let client = ScriptedHTTPClient([.status(503), .status(503, headers: ["Retry-After": "60"]), .status(200)])
    let clock = FakeRetryClock()
    let (exporter, base) = makeTraceExporter(client, clock: clock, timeout: 10)

    XCTAssertEqual(exporter.export(spans: [spanData()]), .failure)
    XCTAssertEqual(client.sentRequests.count, 2)
    XCTAssertEqual(clock.sleeps, [1])
    XCTAssertEqual(base.snapshotPending().count, 1)
  }

  func testExplicitTimeoutShorterThanConfigBoundsRetries() {
    let client = ScriptedHTTPClient([.status(503), .status(200)])
    let clock = FakeRetryClock()
    let (exporter, _) = makeTraceExporter(client, clock: clock, timeout: 30)

    XCTAssertEqual(exporter.export(spans: [spanData()], explicitTimeout: 0.5), .failure)
    XCTAssertEqual(client.sentRequests.count, 1)
    XCTAssertTrue(clock.sleeps.isEmpty)
  }

  func testSuccessfulResponseWithErrorStatusFromCustomClientIsClassified() {
    final class SuccessOnAnyStatusClient: HTTPClient, @unchecked Sendable {
      var codes: [Int]
      var sent = 0
      init(codes: [Int]) { self.codes = codes }
      func send(request: URLRequest, completion: @escaping (Result<HTTPURLResponse, Error>) -> Void) {
        sent += 1
        let code = codes.isEmpty ? 200 : codes.removeFirst()
        completion(.success(HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!))
      }

      func send(request: URLRequest) async throws -> HTTPURLResponse {
        fatalError("unused")
      }
    }
    let client = SuccessOnAnyStatusClient(codes: [503, 200])
    let base = OtlpHttpExporterBase<SpanData>(endpoint: defaultOltpHttpTracesEndpoint(),
                                              httpClient: client,
                                              envVarHeaders: nil,
                                              retryEnvironment: FakeRetryClock().environment)
    XCTAssertEqual(OtlpHttpTraceExporter(base: base).export(spans: [spanData()]), .success)
    XCTAssertEqual(client.sent, 2)
  }

  func testLogAndMetricExportersRetry() {
    let logClient = ScriptedHTTPClient([.status(503), .status(200)])
    let logBase = OtlpHttpExporterBase<ReadableLogRecord>(endpoint: defaultOltpHttpLoggingEndpoint(),
                                                          httpClient: logClient,
                                                          envVarHeaders: nil,
                                                          retryEnvironment: FakeRetryClock().environment)
    let record = ReadableLogRecord(resource: Resource(),
                                   instrumentationScopeInfo: InstrumentationScopeInfo(name: "scope"),
                                   timestamp: Date(),
                                   attributes: [:])
    XCTAssertEqual(OtlpHttpLogExporter(base: logBase).export(logRecords: [record]), .success)
    XCTAssertEqual(logClient.sentRequests.count, 2)

    let metricClient = ScriptedHTTPClient([.status(503), .status(200)])
    let metricBase = OtlpHttpExporterBase<MetricData>(endpoint: defaultOtlpHttpMetricsEndpoint(),
                                                      httpClient: metricClient,
                                                      envVarHeaders: nil,
                                                      retryEnvironment: FakeRetryClock().environment)
    let metricExporter = OtlpHttpMetricExporter(base: metricBase,
                                                aggregationTemporalitySelector: AggregationTemporality.alwaysCumulative(),
                                                defaultAggregationSelector: AggregationSelector.instance)
    XCTAssertEqual(metricExporter.export(metrics: [MetricData.empty]), .success)
    XCTAssertEqual(metricClient.sentRequests.count, 2)
  }

  func testFlushRetriesAndDropsPermanentlyRejectedSignals() {
    let client = ScriptedHTTPClient([.error(UnclassifiedError()), .status(503), .status(413)])
    let clock = FakeRetryClock()
    let (exporter, base) = makeTraceExporter(client, clock: clock)

    XCTAssertEqual(exporter.export(spans: [spanData()]), .failure)
    XCTAssertEqual(base.snapshotPending().count, 1)

    XCTAssertEqual(exporter.flush(), .failure)
    XCTAssertEqual(client.sentRequests.count, 3)
    XCTAssertEqual(clock.sleeps, [1])
    XCTAssertTrue(base.snapshotPending().isEmpty)
  }

  func testRequeueKeepsOnlyTheNewestSignalsPastTheCap() {
    let client = ScriptedHTTPClient([.error(UnclassifiedError()), .error(UnclassifiedError())])
    let (exporter, base) = makeTraceExporter(client, clock: FakeRetryClock(), maxPendingSignals: 3)
    let older = (0 ..< 2).map { _ in spanData() }
    let newer = (0 ..< 2).map { _ in spanData() }

    _ = exporter.export(spans: older)
    _ = exporter.export(spans: newer)

    XCTAssertEqual(base.snapshotPending().map(\.spanId), [older[1].spanId] + newer.map(\.spanId))
  }
}
