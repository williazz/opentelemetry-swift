/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

@testable import AppHang
import Foundation
import InMemoryExporter
import OpenTelemetryApi
@testable import OpenTelemetrySdk
import Sessions
import XCTest

/// Persistence whose next write, once armed, blocks until it is released, so a session reset can
/// be held mid-persistence for as long as a test needs.
private final class BlockingSessionPersistence: SessionPersistence, @unchecked Sendable {
  let writeStarted = DispatchSemaphore(value: 0)
  private let release = DispatchSemaphore(value: 0)
  private let lock = NSLock()
  private var data: Data?
  private var blocksNextWrite = false

  func blockNextWrite() {
    lock.withLock { blocksNextWrite = true }
  }

  func releaseWrite() {
    release.signal()
  }

  func read() -> Data? {
    lock.withLock { data }
  }

  @discardableResult
  func write(_ data: Data) -> Bool {
    let blocks = lock.withLock {
      defer { blocksNextWrite = false }
      return blocksNextWrite
    }
    if blocks {
      writeStarted.signal()
      _ = release.wait(timeout: .now() + 30)
    }
    lock.withLock { self.data = data }
    return true
  }

  @discardableResult
  func clear() -> Bool {
    lock.withLock { data = nil }
    return true
  }
}

/// Hangs and ANRs are recorded on the watchdog thread, often while the main thread is stuck in
/// session work. They must reach the exporter through the real session processors while another
/// thread holds the session lock, rather than wait for it.
final class SessionAttributionTests: XCTestCase {
  /// The test thread waits on semaphores rather than `wait(for:)`, so the main run loop doesn't
  /// run the session store's save timer into the blocked persistence.
  func testHangAndANRAreRecordedWhileASessionResetHoldsTheSessionLock() throws {
    let persistence = BlockingSessionPersistence()
    let manager = try SessionManager(configuration: .default, persistence: persistence)
    let session = manager.getSession()
    let spans = InMemoryExporter()
    let logs = InMemoryLogRecordExporter()
    let tracerProvider = TracerProviderSdk(spanProcessors: [
      SessionSpanProcessor(sessionManager: manager),
      SimpleSpanProcessor(spanExporter: spans),
    ])
    let loggerProvider = LoggerProviderBuilder()
      .with(processors: [SessionLogRecordProcessor(nextProcessor: SimpleLogRecordProcessor(logRecordExporter: logs),
                                                   sessionManager: manager)])
      .build()
    OpenTelemetry.registerTracerProvider(tracerProvider: tracerProvider)
    OpenTelemetry.registerLoggerProvider(loggerProvider: loggerProvider)

    persistence.blockNextWrite()
    let resetFinished = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
      manager.resetSession()
      resetFinished.signal()
    }
    defer {
      persistence.releaseWrite()
      _ = resetFinished.wait(timeout: .now() + 30)
    }
    XCTAssertEqual(persistence.writeStarted.wait(timeout: .now() + 5), .success, "the reset is persisting")
    let current = try XCTUnwrap(manager.peekSession())
    XCTAssertNotEqual(current.id, session.id, "the reset made its new session current before persisting it")

    let recorded = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
      let reader = NoMainThreadStackTraceReader()
      HangRecorder(scope: AppHangInstrumentation.instrumentationScope,
                   stackTraceReader: reader,
                   isTraced: { false },
                   recordsHangsWhileTraced: false)
        .record(HangDetector.Hang(start: Date(), duration: 1, stackTrace: nil))
      // No session of its own, so the ANR goes through `SessionLogRecordProcessor`'s lookup.
      _ = ANRRecorder(scope: AppHangInstrumentation.instrumentationScope,
                      stackTraceReader: reader,
                      store: nil,
                      currentSession: { nil },
                      isTraced: { false },
                      recordsHangsWhileTraced: false)
        .record(HangDetector.ANR(start: Date(), startUptime: 0, duration: 5, stackTrace: nil), stackTrace: nil)
      recorded.signal()
    }
    XCTAssertEqual(recorded.wait(timeout: .now() + 5), .success, "recording waited for the session lock")

    tracerProvider.forceFlush()
    XCTAssertEqual(spans.getFinishedSpanItems().first?.attributes["session.id"], .string(current.id))
    XCTAssertEqual(logs.getFinishedLogRecords().first?.attributes["session.id"], .string(current.id))
  }
}
