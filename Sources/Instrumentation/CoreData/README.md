# Core Data Instrumentation

Status: experimental. Span and attribute names can change in any release. The `ios.coredata.*` attributes are at `development` stability in this repository's [federated registry](../SemanticConventions/model/swift/coredata.yaml).

**`CoreDataInstrumentation`** records a span for each Core Data fetch, count and save the app makes. These are the operations Instruments shows in its Data Fetches and Data Saves instruments, so a slow screen can be traced to the query or save behind it in production.

```mermaid
sequenceDiagram
  participant App
  participant Context as NSManagedObjectContext
  participant Store as SQLite store
  App->>Context: fetch(request)
  Note over Context: span "fetch Item" starts
  Context->>Store: SELECT
  Store-->>Context: rows
  Note over Context: db.response.returned_rows, span ends
  Context-->>App: objects
```

## Setup

Install once, after the tracer provider is registered or before; each span uses the provider registered when the operation runs.

```swift
import CoreDataInstrumentation

CoreDataInstrumentation.install()
```

Installing again does nothing. There is no configuration.

## Spans

Scope `io.opentelemetry.coredata`, kind `CLIENT`, a child of whatever span is active on the calling thread.

| Span name | Wraps | Attributes |
| --- | --- | --- |
| `fetch <entity>` | `-[NSManagedObjectContext executeFetchRequest:error:]`, which `fetch(_:)` calls | `db.system.name`, `db.operation.name` = `fetch`, `db.collection.name`, `db.response.returned_rows` |
| `count <entity>` | `countForFetchRequest:error:`, which `count(for:)` calls | `db.system.name`, `db.operation.name` = `count`, `db.collection.name` |
| `save` | `save:` | `db.system.name`, `db.operation.name` = `save`, `ios.coredata.inserted_objects`, `ios.coredata.updated_objects`, `ios.coredata.deleted_objects`, `ios.coredata.context.has_parent` |

- `db.system.name` is `coredata`, which the upstream registry doesn't list.
- A failed operation sets the span status to error, and `error.type` to the `NSError` domain and code, such as `NSCocoaErrorDomain:133020`.
- An operation Core Data runs inside another on the same thread, such as a fetch inside a save, isn't recorded separately.

<dl>
<dt><code>ios.coredata.inserted_objects</code>, <code>ios.coredata.updated_objects</code>, <code>ios.coredata.deleted_objects</code></dt>
<dd>How many objects the context held as inserted, updated and deleted when the save began. A save with no changes still records a span with all three at 0, because Core Data still does work for it and Instruments records it too.</dd>
<dt><code>ios.coredata.context.has_parent</code></dt>
<dd><code>true</code> when the context has a parent context, so the save only pushes its changes into the parent. Only a save with <code>false</code> writes to the store, and only those appear in Instruments' Data Saves.</dd>
<dt><code>ios.coredata.dropped_operations</code></dt>
<dd>How many operations went unrecorded since the previous span because of the rate limit. Present only when at least one was dropped.</dd>
</dl>

## Timing

A fetch span covers the whole `executeFetchRequest:error:` call. On the iOS simulator it starts within about 10 µs of Instruments' fetch interval and lasts 3 to 35 µs longer.

A save span covers the whole `save:` call: validation, the store write and the change notifications. That is what the calling thread waits for, so it's longer than Instruments' Data Saves interval, which covers only the store write.

## Limits

- **Rate.** At most 30 operations are recorded at once, then one more each second. That caps the payload at about 12 KB a minute however busy Core Data is.
- **Faults.** Firing a fault isn't recorded. Core Data fires faults inside a private handler with no public hook, so Instruments' Data Faults has no production counterpart.
- **SwiftData.** `ModelContext` is Swift-only and isn't wrapped.
- **Subclasses.** A context subclass that overrides `save:` or `executeFetchRequest:error:` without calling `super` isn't recorded.

## How it works

`install()` replaces the three methods' implementations on `NSManagedObjectContext` with wrappers. Each wrapper calls the original with the caller's arguments and returns its result unchanged. No private API is used.
