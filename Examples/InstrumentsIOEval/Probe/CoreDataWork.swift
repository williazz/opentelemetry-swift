/*
 * Copyright The OpenTelemetry Authors
 * SPDX-License-Identifier: Apache-2.0
 */

import CoreData
import Foundation

/// A fixed script of Core Data fetches, counts and saves on a SQLite store, each in a `truth` signpost.
enum CoreDataWork {
  static func model() -> NSManagedObjectModel {
    let owner = NSEntityDescription()
    owner.name = "Owner"
    owner.managedObjectClassName = "NSManagedObject"
    let item = NSEntityDescription()
    item.name = "Item"
    item.managedObjectClassName = "NSManagedObject"
    let ownerName = NSAttributeDescription()
    ownerName.name = "name"
    ownerName.attributeType = .stringAttributeType
    let itemName = NSAttributeDescription()
    itemName.name = "name"
    itemName.attributeType = .stringAttributeType
    let value = NSAttributeDescription()
    value.name = "value"
    value.attributeType = .integer64AttributeType
    let toOwner = NSRelationshipDescription()
    toOwner.name = "owner"
    toOwner.destinationEntity = owner
    toOwner.maxCount = 1
    toOwner.deleteRule = .nullifyDeleteRule
    let toItems = NSRelationshipDescription()
    toItems.name = "items"
    toItems.destinationEntity = item
    toItems.maxCount = 0
    toItems.deleteRule = .cascadeDeleteRule
    toOwner.inverseRelationship = toItems
    toItems.inverseRelationship = toOwner
    owner.properties = [ownerName, toItems]
    item.properties = [itemName, value, toOwner]
    let model = NSManagedObjectModel()
    model.entities = [owner, item]
    return model
  }

  static func makeCoordinator(_ name: String) -> NSPersistentStoreCoordinator {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    for suffix in ["", "-wal", "-shm"] {
      try? FileManager.default.removeItem(atPath: url.path + suffix)
    }
    let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model())
    _ = try! coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url)
    return coordinator
  }

  static func insert(_ count: Int, into context: NSManagedObjectContext, owners: Int) {
    var made: [NSManagedObject] = []
    for o in 0 ..< owners {
      let owner = NSEntityDescription.insertNewObject(forEntityName: "Owner", into: context)
      owner.setValue("o\(o)", forKey: "name")
      made.append(owner)
    }
    for i in 0 ..< count {
      let item = NSEntityDescription.insertNewObject(forEntityName: "Item", into: context)
      item.setValue("i\(i)", forKey: "name")
      item.setValue(Int64(i), forKey: "value")
      if !made.isEmpty {
        item.setValue(made[i % made.count], forKey: "owner")
      }
    }
  }

  static func run() {
    let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
    context.persistentStoreCoordinator = makeCoordinator("eval.sqlite")
    context.performAndWait {
      Scenarios.truth("kind=save inserts=520") {
        insert(500, into: context, owners: 20)
        try! context.save()
      }
      context.reset()
    }
    Thread.sleep(forTimeInterval: 0.2)
    context.performAndWait {
      let items: [NSManagedObject] = Scenarios.truth("kind=fetch entity=Item") {
        try! context.fetch(NSFetchRequest<NSManagedObject>(entityName: "Item"))
      }
      for k in 0 ..< 5 {
        Scenarios.truth("kind=fetch entity=Item predicate=1 k=\(k)") {
          let request = NSFetchRequest<NSManagedObject>(entityName: "Item")
          request.predicate = NSPredicate(format: "value < %d", k * 50)
          _ = try! context.fetch(request)
        }
      }
      Scenarios.truth("kind=fetch entity=Owner") {
        _ = try! context.fetch(NSFetchRequest<NSManagedObject>(entityName: "Owner"))
      }
      Scenarios.truth("kind=save empty=1") { try! context.save() }
      Scenarios.truth("kind=count entity=Item") {
        _ = try! context.count(for: NSFetchRequest<NSManagedObject>(entityName: "Item"))
      }
      for k in 0 ..< 5 {
        Scenarios.truth("kind=save updates=20 k=\(k)") {
          for item in items[(k * 20) ..< (k * 20 + 20)] {
            item.setValue(Int64(k), forKey: "value")
          }
          try! context.save()
        }
      }
      Scenarios.truth("kind=save deletes=10") {
        for item in items[200 ..< 210] {
          context.delete(item)
        }
        try! context.save()
      }
      let child = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
      child.parent = context
      child.performAndWait {
        Scenarios.truth("kind=save child=1 inserts=10") {
          insert(10, into: child, owners: 0)
          try! child.save()
        }
      }
      Scenarios.truth("kind=save parent-push=1 inserts=10") { try! context.save() }
    }
    Thread.sleep(forTimeInterval: 0.5)
  }
}
