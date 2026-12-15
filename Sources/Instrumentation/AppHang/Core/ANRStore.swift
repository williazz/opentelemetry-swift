/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import Foundation

/// Everything a `device.anr` log event carries, so the launch after the one that hung can emit
/// the same record.
struct ANRRecord: Codable, Equatable, Sendable {
  /// `log.record.uid`, which lets a backend drop the copy of an ANR that was both emitted live
  /// and replayed by the next launch.
  let uid: String
  /// When the main thread started the work it hung in: the log record's timestamp.
  let start: Date
  /// When the watchdog reported the hang as an ANR: the log record's observed timestamp.
  let detected: Date
  let message: String
  let stacktrace: String
  let sessionId: String?
  let previousSessionId: String?
}

/// The ANRs whose app may not survive them, one JSON file each, kept until the main thread
/// recovers or the next launch reports them.
///
/// Files rather than `UserDefaults`, because a hung app is about to be killed and only a file
/// that has reached the disk outlives that: each record is written to a temporary file, synced,
/// and renamed into place, so a record is either whole or absent.
struct ANRStore: Sendable {
  let directory: URL

  /// `Library/Application Support/<bundle identifier>/io.opentelemetry.apphang`, or `nil` where
  /// the system has no Application Support directory for the app. The bundle identifier keeps
  /// apps that share one Application Support directory, as unsandboxed macOS apps do, from
  /// reporting each other's ANRs.
  static func applicationSupport() -> ANRStore? {
    guard let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory,
                                                            in: .userDomainMask).first else {
      return nil
    }
    return ANRStore(directory: applicationSupport
      .appendingPathComponent(Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName, isDirectory: true)
      .appendingPathComponent(AppHangInstrumentation.instrumentationScope, isDirectory: true))
  }

  func save(_ record: ANRRecord) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = url(forUID: record.uid)
    let temporary = file.appendingPathExtension("tmp")
    try JSONEncoder().encode(record).write(to: temporary)
    let handle = try FileHandle(forWritingTo: temporary)
    defer { try? handle.close() }
    try handle.synchronize()
    try FileManager.default.moveItem(at: temporary, to: file)
  }

  func delete(uid: String) {
    try? FileManager.default.removeItem(at: url(forUID: uid))
  }

  /// Every stored record. A file that can't be decoded, such as a temporary file left by a kill
  /// mid-write, is deleted, because it would never decode on a later launch either.
  func load() -> [ANRRecord] {
    let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    return files.compactMap { file in
      guard file.pathExtension == "json",
            let data = try? Data(contentsOf: file),
            let record = try? JSONDecoder().decode(ANRRecord.self, from: data) else {
        try? FileManager.default.removeItem(at: file)
        return nil
      }
      return record
    }
  }

  private func url(forUID uid: String) -> URL {
    directory.appendingPathComponent("anr-\(uid).json")
  }
}
