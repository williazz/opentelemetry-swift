//
// Copyright The OpenTelemetry Authors
// SPDX-License-Identifier: Apache-2.0
//

import Foundation
import OpenTelemetryProtocolExporterCommon
import SwiftProtobuf
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import OpenTelemetryApi

/// The outcome of sending one export request, retries included.
enum OtlpHttpSendResult {
  case success
  /// The signals were not delivered. `retryable` is false when the server rejected them
  /// permanently, so sending them again can never succeed.
  case failure(Error, retryable: Bool)
}

/// The clock, sleep and randomness the retry loop uses; tests replace them.
struct OtlpHttpRetryEnvironment: Sendable {
  var now: @Sendable () -> TimeInterval
  var sleep: @Sendable (TimeInterval) -> Void
  var jitter: @Sendable () -> Double

  static let live = OtlpHttpRetryEnvironment(
    now: { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 },
    sleep: { Thread.sleep(forTimeInterval: $0) },
    jitter: { Double.random(in: 0.8 ... 1.2) }
  )
}

final class OtlpHttpExporterBase<Signal: Sendable>: @unchecked Sendable {
  /// HTTP status codes the OTLP specification lists as retryable.
  /// https://github.com/open-telemetry/opentelemetry-proto/blob/main/docs/specification.md#retryable-response-codes
  static var retryableStatusCodes: Set<Int> { [429, 502, 503, 504] }

  let endpoint: URL
  let httpClient: HTTPClient
  let envVarHeaders: [(String, String)]?
  let config: OtlpConfiguration
  let requeueOnFailure: Bool
  let maxPendingSignals: Int
  let retryEnvironment: OtlpHttpRetryEnvironment

  private let lock = Lock()
  private var pendingSignals: [Signal] = []

  // MARK: - Init

  // New initializer with HTTPClient support
  init(endpoint: URL,
       config: OtlpConfiguration = OtlpConfiguration(),
       httpClient: HTTPClient = BaseHTTPClient(),
       envVarHeaders: [(String, String)]? = EnvVarHeaders.attributes,
       requeueOnFailure: Bool = true,
       maxPendingSignals: Int = defaultMaxPendingSignals,
       retryEnvironment: OtlpHttpRetryEnvironment = .live) {
    self.envVarHeaders = envVarHeaders
    self.endpoint = endpoint
    self.config = config
    self.httpClient = httpClient
    self.requeueOnFailure = requeueOnFailure
    self.maxPendingSignals = maxPendingSignals
    self.retryEnvironment = retryEnvironment
  }

  // Deprecated initializer for backward compatibility
  @available(*, deprecated, message: "Use init(endpoint:config:httpClient:envVarHeaders:requeueOnFailure:) instead")
  init(endpoint: URL,
       config: OtlpConfiguration = OtlpConfiguration(),
       useSession: URLSession? = nil,
       envVarHeaders: [(String, String)]? = EnvVarHeaders.attributes,
       requeueOnFailure: Bool = true) {
    self.envVarHeaders = envVarHeaders
    self.endpoint = endpoint
    self.config = config
    self.requeueOnFailure = requeueOnFailure
    maxPendingSignals = defaultMaxPendingSignals
    retryEnvironment = .live
    if let providedSession = useSession {
      self.httpClient = BaseHTTPClient(session: providedSession)
    } else {
      self.httpClient = BaseHTTPClient()
    }
  }

  func drainPending(adding signals: [Signal]) -> [Signal] {
    lock.withLock {
      pendingSignals.append(contentsOf: signals)
      let sending = pendingSignals
      pendingSignals = []
      return sending
    }
  }

  func requeue(_ signals: [Signal]) {
    guard requeueOnFailure else { return }
    let droppedCount: Int = lock.withLock {
      pendingSignals.append(contentsOf: signals)
      let overflow = max(0, pendingSignals.count - maxPendingSignals)
      pendingSignals.removeFirst(overflow)
      return overflow
    }
    if droppedCount > 0 {
      OpenTelemetry.instance.feedbackHandler?("Dropped \(droppedCount) pending signals: the retry queue holds at most \(maxPendingSignals)")
    }
  }

  func snapshotPending() -> [Signal] {
    lock.withLock { pendingSignals }
  }

  func dropFlushed(count sentCount: Int) {
    lock.withLockVoid {
      let n = min(sentCount, pendingSignals.count)
      pendingSignals.removeFirst(n)
    }
  }

  /// Sends `request`, retrying transient failures under `config.retryPolicy`.
  ///
  /// Every attempt and every backoff fits within `timeout`: a retry whose backoff would
  /// end past it is not made, and the export fails instead. When the send fails but an
  /// attempt that timed out succeeds later, `onLateSuccess` runs once.
  func send(_ request: URLRequest, timeout: TimeInterval,
            onLateSuccess: (() -> Void)? = nil) -> OtlpHttpSendResult {
    let lateDelivery = LateDelivery(action: onLateSuccess)
    let result = sendWithRetries(request, timeout: timeout, lateDelivery: lateDelivery)
    if case .failure = result {
      lateDelivery.sendFailed()
    }
    return result
  }

  private func sendWithRetries(_ request: URLRequest, timeout: TimeInterval,
                               lateDelivery: LateDelivery) -> OtlpHttpSendResult {
    let deadline = retryEnvironment.now() + timeout
    let maxAttempts = config.retryPolicy?.maxAttempts ?? 1
    var request = request
    var attempt = 1
    while true {
      let remaining = deadline - retryEnvironment.now()
      request.timeoutInterval = remaining
      let failure: (error: Error, retryAfter: TimeInterval?)
      switch sendOnce(request, timeout: remaining, lateDelivery: lateDelivery) {
      case .success:
        return .success
      case let .permanentFailure(error):
        return .failure(error, retryable: false)
      case let .unknownFailure(error):
        return .failure(error, retryable: true)
      case let .transientFailure(error, retryAfter):
        failure = (error, retryAfter)
      }

      guard let policy = config.retryPolicy, attempt < maxAttempts else {
        return .failure(failure.error, retryable: true)
      }
      let delay = failure.retryAfter ?? policy.backoff(afterAttempt: attempt, jitter: retryEnvironment.jitter())
      guard delay < deadline - retryEnvironment.now() else {
        return .failure(failure.error, retryable: true)
      }
      OpenTelemetry.instance.feedbackHandler?("OTLP export attempt \(attempt) of \(maxAttempts) failed: \(failure.error). Retrying in \(delay)s")
      retryEnvironment.sleep(delay)
      attempt += 1
    }
  }

  private enum AttemptResult {
    case success
    case transientFailure(Error, retryAfter: TimeInterval?)
    case permanentFailure(Error)
    case unknownFailure(Error)
  }

  private func sendOnce(_ request: URLRequest, timeout: TimeInterval, lateDelivery: LateDelivery) -> AttemptResult {
    let box = AttemptResultBox()
    httpClient.send(request: request) { result in
      box.complete(result)
    }
    guard let result = box.wait(timeout: timeout, onLateResult: { late in
      if case let .success(response) = late, (200 ..< 300).contains(response.statusCode) {
        lateDelivery.attemptSucceededLate()
      }
    }) else {
      return .transientFailure(HTTPClientError(description: "OTLP export timed out after \(timeout)s"), retryAfter: nil)
    }

    let response: HTTPURLResponse
    switch result {
    case let .success(httpResponse):
      response = httpResponse
    case let .failure(error):
      if let httpError = error as? HTTPClientError, let httpResponse = httpError.response {
        response = httpResponse
      } else if let urlError = error as? URLError, Self.isTransient(urlError) {
        return .transientFailure(error, retryAfter: nil)
      } else {
        return .unknownFailure(error)
      }
    }

    let statusCode = response.statusCode
    if (200 ..< 300).contains(statusCode) {
      return .success
    }
    let error = HTTPClientError(description: "HTTP request failed with status code: \(statusCode)", response: response)
    guard Self.retryableStatusCodes.contains(statusCode) else {
      return .permanentFailure(error)
    }
    return .transientFailure(error, retryAfter: Self.retryAfter(response))
  }

  /// Connection failures the OTLP specification says to retry: the server could not be
  /// reached, or it disconnected without responding.
  private static func isTransient(_ error: URLError) -> Bool {
    switch error.code {
    case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
         .dnsLookupFailed, .notConnectedToInternet, .badServerResponse:
      return true
    default:
      return false
    }
  }

  /// The delay a `Retry-After` header asks for, as delay-seconds or an HTTP-date.
  /// https://www.rfc-editor.org/rfc/rfc9110#section-10.2.3
  static func retryAfter(_ response: HTTPURLResponse, now: Date = Date()) -> TimeInterval? {
    guard let value = response.value(forHTTPHeaderField: retryAfterHeader)?
      .trimmingCharacters(in: .whitespaces) else {
      return nil
    }
    if let seconds = Int(value), seconds >= 0 {
      return TimeInterval(seconds)
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "GMT")
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
    guard let date = formatter.date(from: value) else {
      return nil
    }
    return max(0, date.timeIntervalSince(now))
  }

  func createRequest(body: Message, endpoint: URL) -> URLRequest {
    var request = URLRequest(url: endpoint)

    if let headers = envVarHeaders ?? config.headersForExport() {
      headers.forEach { key, value in
        request.addValue(value, forHTTPHeaderField: key)
      }
    }

    do {
      let rawData = try body.serializedData()
      request.httpMethod = "POST"
      request.setValue(Headers.getUserAgentHeader(), forHTTPHeaderField: Constants.HTTP.userAgent)
      request.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")

      var compressedData = rawData

      #if canImport(Compression)
        switch config.compression {
        case .gzip:
          if let data = rawData.gzip() {
            compressedData = data
            request.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
          }

        case .deflate:
          if let data = rawData.deflate() {
            compressedData = data
            request.setValue("deflate", forHTTPHeaderField: "Content-Encoding")
          }

        case .none:
          break
        }
      #endif

      // Apply final data. Could be compressed or raw
      // but it doesn't matter here
      request.httpBody = compressedData
    } catch {
      OpenTelemetry.instance.feedbackHandler?("Error serializing body: \(error)")
    }
    return request
  }
}

// Defined outside the generic exporter base, which cannot hold static stored properties.
private let retryAfterHeader = "Retry-After"

/// Signals kept for the next export after a transient failure. Past this many, the oldest are dropped.
let defaultMaxPendingSignals = 2048

/// Holds one attempt's result. A response that arrives after the attempt timed out goes to
/// the handler `wait` was given instead.
private final class AttemptResultBox: @unchecked Sendable {
  private let semaphore = DispatchSemaphore(value: 0)
  private let lock = NSLock()
  private var result: Result<HTTPURLResponse, Error>?
  private var onLateResult: ((Result<HTTPURLResponse, Error>) -> Void)?

  func complete(_ result: Result<HTTPURLResponse, Error>) {
    lock.lock()
    if let onLateResult {
      lock.unlock()
      onLateResult(result)
      return
    }
    self.result = result
    lock.unlock()
    semaphore.signal()
  }

  func wait(timeout: TimeInterval,
            onLateResult: @escaping (Result<HTTPURLResponse, Error>) -> Void) -> Result<HTTPURLResponse, Error>? {
    let arrived = semaphore.wait(timeout: .now() + max(0, timeout)) == .success
    lock.lock()
    defer { lock.unlock() }
    if !arrived, result == nil {
      self.onLateResult = onLateResult
    }
    return result
  }
}

/// Runs a send's late-success action once, if the send failed and one of its timed-out
/// attempts was delivered after all.
private final class LateDelivery: @unchecked Sendable {
  private let lock = NSLock()
  private let action: (() -> Void)?
  private var sendHasFailed = false
  private var deliveredLate = false
  private var fired = false

  init(action: (() -> Void)?) {
    self.action = action
  }

  func attemptSucceededLate() {
    lock.lock()
    deliveredLate = true
    let fire = sendHasFailed && !fired
    fired = fired || fire
    lock.unlock()
    if fire { action?() }
  }

  func sendFailed() {
    lock.lock()
    sendHasFailed = true
    let fire = deliveredLate && !fired
    fired = fired || fire
    lock.unlock()
    if fire { action?() }
  }
}
