# Thesis: Core Data fetches and saves against Data Fetches and Data Saves

Written and committed before the first measured run. Scored by `score/score.py coredata`. Branch under test: `dev/instruments-core-data` at 680b441f.

## Signal

`CoreDataInstrumentation.install()` wraps `-[NSManagedObjectContext executeFetchRequest:error:]`, `countForFetchRequest:error:` and `save:`, and emits one CLIENT span per call in scope `io.opentelemetry.coredata`:

- Name: `fetch <entity>`, `count <entity>` or `save`.
- `db.system.name` = `coredata`, `db.operation.name`, and `db.collection.name` (the entity).
- `db.response.returned_rows` on fetches.
- On saves: `ios.coredata.inserted_objects`, `ios.coredata.updated_objects`, `ios.coredata.deleted_objects` and `ios.coredata.context.has_parent`.
- Rate limit: 30 at once and one more per second. A span after a drop carries `ios.coredata.dropped_operations`.

## Truth

xctrace 27.2 `Data Fetches` (table `core-data-fetch`: start, duration, entity, count) and `Data Saves` (`core-data-save`: start, duration). Core Data writes these from its own signposts.

From the simulator pilot (not scored):

- Instruments records every fetch, every count (as a fetch returning 1 row) and every save that reaches the store, including a save with no changes.
- It doesn't record a child context's save, which only pushes changes into the parent.
- The save signpost covers the store write only, so it sits inside the `save:` call.
- A save that deletes objects with relationships runs a fetch of its own, which Instruments records. The instrumentation records only the outermost operation, so the scorer drops truth fetches inside the probe's `kind=save` truth signposts, which wrap each `save:` call.

## Scenario `coredata` (`Probe/CoreDataWork.swift`)

On a fresh SQLite store, a private-queue context runs, in order:

1. Save 520 inserts.
2. Fetch all items, then 5 predicate fetches returning 0, 50, 100, 150 and 200 rows.
3. Fetch the owners.
4. Save with no changes.
5. Count the items.
6. Run 5 saves of 20 updates each, then a save of 10 deletes.
7. A child context saves 10 inserts, then the parent saves them to the store.

That is 8 scored truth fetch rows (plus Core Data's own fetch inside the delete save) and 9 truth saves per run (10 save spans, one of them the child's).

## Rules (n = 5 runs per phone; each phone must pass on its own)

1. Fetch recall: at least 98 % of truth fetch rows are matched by a fetch or count span starting within 5 ms (pooled).
2. Fetch precision: at least 98 % of fetch and count spans are matched.
3. Rows: every matched fetch span's `db.response.returned_rows` equals the truth's count, and every count span matches a truth row of count 1.
4. Fetch start error |span − truth|: p50 ≤ 50 µs, p95 ≤ 500 µs.
5. Fetch duration error (span − truth): p50 between 0 and 100 µs.
6. Save recall: at least 98 % of truth saves lie inside a save span with `has_parent` false, give or take 100 µs.
7. Save precision: at least 98 % of save spans with `has_parent` false are matched.
8. Every save span's object counts equal the counts in the `truth` signpost around it, and only the child's save has `has_parent` true.

Save durations are reported, not gated: the span covers the whole `save:` call, which is what the calling thread waits on, so it is longer than Apple's store write.

## Not covered

Data Faults: n/a in prod. Faults fire inside Core Data's private fault handler, which exposes no public hook. `awakeFromFetch` also fires on row-cache hits that Instruments doesn't count, subclasses can override it without calling super, and it runs once per object. Instruments reads Core Data's own tracing-only signposts. SwiftData's `ModelContext` is pure Swift and isn't wrapped.

## Builds and arms

- **Branch build**: `dev/instruments-io-eval`, which is `dev/instruments-io-eval-base` plus the merges of `dev/instruments-core-data`, `dev/instruments-network-connections` and `dev/instruments-dyld`. The three branches touch disjoint modules, so one build measures each.
- **Base build**: `dev/instruments-io-eval-base`, which is main ce5b1300 plus this probe, with no CoreDataInstrumentation product.
- Both are IOProbe, built Release for iphoneos. Each launch is a fresh process started by `xctrace record --launch`. The probe installs MincoreLaunchInstrumentation, URLSessionInstrumentation and, in the branch build only, CoreDataInstrumentation. A SimpleSpanProcessor writes spans to `Documents/spans.jsonl`.
- **Phones**: phone A and phone B, the two iPhone 17s (iPhone18,3, iOS 27.0), tagged separately. Each runs the full n.

## Clock

The app writes three `sync` signposts before its script and one after it, each carrying `Date()` in nanoseconds. The scorer maps trace time to wall time with the median offset.

## Overhead and payload (shared by the three branches)

- Scenario `tour`, 60 s. Every 5 s the probe runs one 50-row fetch on a main-queue context, one fetch and save on a background context, and one HTTPS GET.
- Branch build vs base build, n = 5 per phone per build, interleaved base, branch, base, and so on.
- The probe reports its own cost in `run.json`:
  - process CPU (`CLOCK_PROCESS_CPUTIME_ID`)
  - main-thread CPU (`thread_info`)
  - `phys_footprint`
  - the OTLP protobuf bytes of every exported span
- Hangs come from xctrace's Hangs instrument over the tour.
- `score/overhead.py` reports the difference of medians, branch minus base, with a 95 % percentile bootstrap (10,000 resamples, seed 1353). The plan's budgets apply to the difference:
  - main-thread share ≤ +0.2 pp
  - CPU ≤ +0.01 cores
  - footprint ≤ +2 MB
  - payload ≤ +20 KB/min
  - hangs: no more than base
- The difference covers all three branches together, so passing it passes each one.
