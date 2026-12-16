/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

#if canImport(CoreData) && canImport(ObjectiveC)

  import CoreData
  import Foundation
  import InstrumentationSemanticConventions
  import ObjectiveC
  import OpenTelemetryApi

  /// Wraps `NSManagedObjectContext`'s fetch, count and save methods. Each wrapper calls the original with the
  /// caller's arguments and returns its result unchanged.
  enum CoreDataSwizzler {
    private typealias FetchIMP = @convention(c) (NSManagedObjectContext, Selector, NSFetchRequest<NSFetchRequestResult>,
                                                 NSErrorPointer) -> NSArray?
    private typealias CountIMP = @convention(c) (NSManagedObjectContext, Selector, NSFetchRequest<NSFetchRequestResult>,
                                                 NSErrorPointer) -> Int
    private typealias SaveIMP = @convention(c) (NSManagedObjectContext, Selector, NSErrorPointer) -> Bool

    static func install(recorder: CoreDataRecorder) {
      let cls = NSManagedObjectContext.self

      let fetchSelector = NSSelectorFromString("executeFetchRequest:error:")
      if let method = class_getInstanceMethod(cls, fetchSelector) {
        let original = unsafeBitCast(method_getImplementation(method), to: FetchIMP.self)
        let block: @convention(block) (NSManagedObjectContext, NSFetchRequest<NSFetchRequestResult>, NSErrorPointer)
          -> NSArray? = { context, request, error in
            guard let span = Reentrancy.enter({ recorder.start(.fetch, entity: request.entityName) }) else {
              return original(context, fetchSelector, request, error)
            }
            defer { Reentrancy.leave() }
            let result = original(context, fetchSelector, request, error)
            if let result {
              span.setAttribute(key: SemanticConventions.Db.responseReturnedRows.rawValue, value: result.count)
            }
            recorder.end(span, error: result == nil ? error?.pointee : nil, failed: result == nil)
            return result
          }
        method_setImplementation(method, imp_implementationWithBlock(block))
      }

      let countSelector = NSSelectorFromString("countForFetchRequest:error:")
      if let method = class_getInstanceMethod(cls, countSelector) {
        let original = unsafeBitCast(method_getImplementation(method), to: CountIMP.self)
        let block: @convention(block) (NSManagedObjectContext, NSFetchRequest<NSFetchRequestResult>, NSErrorPointer)
          -> Int = { context, request, error in
            guard let span = Reentrancy.enter({ recorder.start(.count, entity: request.entityName) }) else {
              return original(context, countSelector, request, error)
            }
            defer { Reentrancy.leave() }
            let result = original(context, countSelector, request, error)
            let failed = result == NSNotFound
            recorder.end(span, error: failed ? error?.pointee : nil, failed: failed)
            return result
          }
        method_setImplementation(method, imp_implementationWithBlock(block))
      }

      let saveSelector = NSSelectorFromString("save:")
      if let method = class_getInstanceMethod(cls, saveSelector) {
        let original = unsafeBitCast(method_getImplementation(method), to: SaveIMP.self)
        let block: @convention(block) (NSManagedObjectContext, NSErrorPointer) -> Bool = { context, error in
          guard context.hasChanges,
                let span = Reentrancy.enter({ recorder.start(.save, entity: nil) })
          else {
            return original(context, saveSelector, error)
          }
          defer { Reentrancy.leave() }
          span.setAttribute(key: FederatedSemanticConventions.Ios.coredataInsertedObjects.rawValue,
                            value: context.insertedObjects.count)
          span.setAttribute(key: FederatedSemanticConventions.Ios.coredataUpdatedObjects.rawValue,
                            value: context.updatedObjects.count)
          span.setAttribute(key: FederatedSemanticConventions.Ios.coredataDeletedObjects.rawValue,
                            value: context.deletedObjects.count)
          span.setAttribute(key: FederatedSemanticConventions.Ios.coredataContextHasParent.rawValue,
                            value: context.parent != nil)
          let saved = original(context, saveSelector, error)
          recorder.end(span, error: saved ? nil : error?.pointee, failed: !saved)
          return saved
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
      }
    }
  }

  /// Keeps an operation Core Data runs inside another, such as the fetch a save may run, out of the telemetry: only
  /// the outermost operation on a thread is recorded.
  private enum Reentrancy {
    private static let key: pthread_key_t = {
      var key = pthread_key_t()
      pthread_key_create(&key, nil)
      return key
    }()

    /// Calls `start` and marks the thread as inside an operation, unless it already is or `start` returns `nil`.
    static func enter(_ start: () -> Span?) -> Span? {
      guard pthread_getspecific(key) == nil, let span = start() else { return nil }
      pthread_setspecific(key, UnsafeRawPointer(bitPattern: 1))
      return span
    }

    static func leave() {
      pthread_setspecific(key, nil)
    }
  }

#endif
