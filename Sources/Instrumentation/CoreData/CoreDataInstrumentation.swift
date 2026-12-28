/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(CoreData) && canImport(ObjectiveC)

  import CoreData
  import Foundation
  import ObjectiveC
  import OpenTelemetryApi

  /// Records a span for each Core Data fetch, count and save, the operations Instruments shows in its Data Fetches
  /// and Data Saves instruments.
  ///
  /// ```swift
  /// CoreDataInstrumentation.install()
  /// ```
  public enum CoreDataInstrumentation {
    public static let instrumentationScopeName = "io.opentelemetry.coredata"

    private static let installLock = NSLock()
    private nonisolated(unsafe) static var recorder: CoreDataRecorder?

    /// Whether `install()` has run.
    package static var hasInstalled: Bool {
      installLock.withLock { recorder != nil }
    }

    /// Starts recording, once per process; later calls do nothing.
    ///
    /// Spans go through the tracer provider registered at the time of each operation.
    public static func install() {
      installLock.withLock {
        guard recorder == nil else { return }
        let recorder = CoreDataRecorder(tracerProvider: { OpenTelemetry.instance.tracerProvider })
        CoreDataSwizzler.install(recorder: recorder)
        self.recorder = recorder
      }
    }
  }

#endif
