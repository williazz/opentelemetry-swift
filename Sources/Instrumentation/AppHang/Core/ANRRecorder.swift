/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation
import OpenTelemetryApi
import Sessions

/// Reports a hang that has lasted `anrThreshold` as a `device.anr` log event, while the main
/// thread is still blocked.
///
/// Each ANR is written to the store before it is emitted, and deleted once the main thread
/// recovers. An app killed during the hang leaves the record behind, and the next launch emits it
/// again with the same `log.record.uid`, in case the live record never left the process.
///
/// The record carries the session it happened in, read without extending or waiting for it,
/// so a replayed ANR is attributed to that session and not to the launch that reports it.
struct ANRRecorder {
  static let eventName = "device.anr"
  /// `exception.type`. A hang reports `hang`, `Crash` the kind of crash.
  static let exceptionType = "anr"

  let scope: String
  let stackTraceReader: MainThreadStackTraceReader
  let store: ANRStore?
  let currentSession: () -> Session?
  let isTraced: () -> Bool
  let recordsHangsWhileTraced: Bool

  /// Read per record, so a `LoggerProvider` registered after the instrumentation was installed
  /// still receives ANRs.
  var logger: Logger {
    OpenTelemetry.instance.loggerProvider.get(instrumentationScopeName: scope)
  }

  /// Stores and emits the ANR. Returns its uid if it was stored, for `recovered(uid:)`.
  func record(_ anr: HangDetector.ANR, stackTrace: CapturedStackTrace?) -> String? {
    guard recordsHangsWhileTraced || !isTraced() else {
      return nil
    }

    let formatted = stackTrace.map { stackTraceReader.format($0, duration: anr.duration) }
    let session = currentSession()
    let record = ANRRecord(uid: UUID().uuidString,
                           start: anr.start,
                           detected: Date(),
                           message: formatted?.message ?? HangStackTraceDefaults.message,
                           stacktrace: formatted?.stacktrace ?? HangStackTraceDefaults.stacktrace,
                           sessionId: session?.id,
                           previousSessionId: session?.previousId)

    var isStored = false
    if let store {
      do {
        try store.save(record)
        isStored = true
      } catch {
        OpenTelemetry.instance.feedbackHandler?(
          "AppHangInstrumentation: an ANR could not be stored, so it is lost if the app is killed: \(error)"
        )
      }
    }
    emit(record)
    return isStored ? record.uid : nil
  }

  /// The main thread recovered from the ANR, so the live record is the only one needed.
  func recovered(uid: String) {
    store?.delete(uid: uid)
  }

  /// Emits the ANRs an earlier launch stored and never saw recover, then deletes them.
  func replayStored() {
    guard let store else {
      return
    }
    for record in store.load() {
      emit(record)
      store.delete(uid: record.uid)
    }
  }

  private func emit(_ record: ANRRecord) {
    var attributes: [String: AttributeValue] = [
      SemanticConventions.Exception.type.rawValue: .string(Self.exceptionType),
      SemanticConventions.Exception.message.rawValue: .string(record.message),
      SemanticConventions.Exception.stacktrace.rawValue: .string(record.stacktrace),
      SemanticConventions.Log.recordUid.rawValue: .string(record.uid),
    ]
    if let sessionId = record.sessionId {
      attributes[SemanticConventions.Session.id.rawValue] = .string(sessionId)
    }
    if let previousSessionId = record.previousSessionId {
      attributes[SemanticConventions.Session.previousId.rawValue] = .string(previousSessionId)
    }
    logger.logRecordBuilder()
      .setEventName(Self.eventName)
      .setTimestamp(record.start)
      .setObservedTimestamp(record.detected)
      .setAttributes(attributes)
      .emit()
  }
}
