/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import CoreData
import Foundation

/// The steady state the overhead and payload budgets are measured on: an app that, every 5 seconds, fetches a page
/// of items on the main queue, saves an edit from a background context and makes one request, for `seconds`.
enum Tour {
  static func run(seconds: TimeInterval) {
    let coordinator = CoreDataWork.makeCoordinator("tour.sqlite")
    let background = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
    background.persistentStoreCoordinator = coordinator
    background.performAndWait {
      CoreDataWork.insert(300, into: background, owners: 10)
      try! background.save()
    }
    let main = DispatchQueue.main.sync { () -> NSManagedObjectContext in
      let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
      context.persistentStoreCoordinator = coordinator
      return context
    }
    let session = URLSession(configuration: NetWork.configuration())
    let end = Date().addingTimeInterval(seconds)
    var tick = 0
    while Date() < end {
      main.performAndWait {
        let request = NSFetchRequest<NSManagedObject>(entityName: "Item")
        request.fetchLimit = 50
        request.fetchOffset = (tick * 50) % 250
        _ = try? main.fetch(request)
      }
      background.performAndWait {
        let request = NSFetchRequest<NSManagedObject>(entityName: "Item")
        request.predicate = NSPredicate(format: "value == %d", tick % 300)
        if let item = (try? background.fetch(request))?.first {
          item.setValue("t\(tick)", forKey: "name")
          try? background.save()
        }
      }
      NetWork.get(session, NetWork.hosts[tick % NetWork.hosts.count])
      tick += 1
      Thread.sleep(forTimeInterval: 5)
    }
  }
}
