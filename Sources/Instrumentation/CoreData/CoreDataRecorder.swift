/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(CoreData) && canImport(ObjectiveC)

  import CoreData
  import Foundation
  import OpenTelemetryApi

  /// Turns one Core Data operation into a span, at most `burst` at once and one more every `interval` seconds.
  final class CoreDataRecorder: @unchecked Sendable {
    static let burst = 20
    static let interval: TimeInterval = 2
    // Core Data has no value in the upstream `db.system.name` registry.
    static let dbSystemName = "coredata"

    /// The attributes in Sources/Instrumentation/SemanticConventions/model/swift/coredata.yaml. Declared here rather
    /// than generated, so branches that each add to the federated registry don't conflict in its generated files.
    enum Attribute: String {
      case insertedObjects = "ios.coredata.inserted_objects"
      case updatedObjects = "ios.coredata.updated_objects"
      case deletedObjects = "ios.coredata.deleted_objects"
      case contextHasParent = "ios.coredata.context.has_parent"
      case droppedOperations = "ios.coredata.dropped_operations"
    }

    enum Operation: String {
      case fetch
      case count
      case save
    }

    private let tracerProvider: () -> TracerProvider
    private let lock = NSLock()
    private var limiter: CoreDataRateLimiter
    private var dropped = 0

    init(tracerProvider: @escaping () -> TracerProvider,
         now: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
      self.tracerProvider = tracerProvider
      limiter = CoreDataRateLimiter(burst: Self.burst, interval: Self.interval, now: now)
    }

    /// A started span, or `nil` when the rate limit drops this operation.
    func start(_ operation: Operation, entity: String?) -> Span? {
      let droppedBefore: Int? = lock.withLock {
        guard limiter.take() else {
          dropped += 1
          return nil
        }
        defer { dropped = 0 }
        return dropped
      }
      guard let droppedBefore else { return nil }
      let name = entity.map { "\(operation.rawValue) \($0)" } ?? operation.rawValue
      let builder = tracerProvider()
        .get(instrumentationName: CoreDataInstrumentation.instrumentationScopeName, instrumentationVersion: nil)
        .spanBuilder(spanName: name)
        .setSpanKind(spanKind: .client)
        .setAttribute(key: SemanticConventions.Db.systemName.rawValue, value: Self.dbSystemName)
        .setAttribute(key: SemanticConventions.Db.operationName.rawValue, value: operation.rawValue)
      if let entity {
        builder.setAttribute(key: SemanticConventions.Db.collectionName.rawValue, value: entity)
      }
      if droppedBefore > 0 {
        builder.setAttribute(key: Attribute.droppedOperations.rawValue,
                             value: droppedBefore)
      }
      return builder.startSpan()
    }

    func end(_ span: Span, error: NSError?, failed: Bool) {
      if failed {
        let type = error.map { "\($0.domain):\($0.code)" } ?? "_OTHER"
        span.setAttribute(key: SemanticConventions.Error.type.rawValue, value: type)
        span.status = .error(description: error?.localizedDescription ?? type)
      }
      span.end()
    }
  }

  /// A token bucket: `burst` tokens, one more every `interval` seconds.
  struct CoreDataRateLimiter {
    private let burst: Double
    private let intervalNanoseconds: Double
    private let now: () -> UInt64
    private var tokens: Double
    private var updated: UInt64

    init(burst: Int, interval: TimeInterval, now: @escaping () -> UInt64) {
      self.burst = Double(max(burst, 1))
      intervalNanoseconds = max(interval, 0) * 1e9
      self.now = now
      tokens = self.burst
      updated = now()
    }

    mutating func take() -> Bool {
      let time = now()
      if intervalNanoseconds > 0 {
        tokens = min(burst, tokens + Double(time &- updated) / intervalNanoseconds)
      } else {
        tokens = burst
      }
      updated = time
      guard tokens >= 1 else { return false }
      tokens -= 1
      return true
    }
  }

#endif
