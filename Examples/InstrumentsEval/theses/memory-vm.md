# Thesis: Vitals memory metrics against Allocations, VM Tracker and Virtual Memory Trace

Preregistered before any measured run. Branch under test: `dev/instruments-memory-vm` (williazz/opentelemetry-swift; carries `dev/instruments-memory-pressure` and `fix(metrics): record observable long measurements as longs`), first measured at the SHA named in the queue row. Harness: `dev/instruments-memory-eval`.

## Question

Do Vitals' memory metrics report what Allocations, VM Tracker and Virtual Memory Trace record for the same process, on both iPhone 17s, within the overhead and payload budgets?

## What the branch emits

Asynchronous instruments in scope `io.opentelemetry.vitals`, read at each collection (all of one collection share one reading), once the app has a `MeterProvider`:

| Metric | Instrument | Unit | Source | Semconv |
| --- | --- | --- | --- | --- |
| `process.memory.usage` | UpDownCounter | By | `task_vm_info.phys_footprint` | upstream metric |
| `process.memory.virtual` | UpDownCounter | By | `task_vm_info.virtual_size` | upstream metric |
| `process.paging.faults` {`system.paging.fault.type`=`minor`\|`major`} | Counter | {fault} | `getrusage` `ru_minflt`, `ru_majflt` | upstream metric |
| `process.memory.resident` | UpDownCounter | By | `task_vm_info.resident_size` | federated |
| `process.memory.compressed` | UpDownCounter | By | `task_vm_info.compressed` | federated |
| `process.memory.heap.usage` | UpDownCounter | By | `malloc_zone_statistics(NULL).size_in_use` | federated |
| `process.memory.heap.allocations` | UpDownCounter | {allocation} | `malloc_zone_statistics(NULL).blocks_in_use` | federated |

## Truth table

Scenario `mem-vm`: 3 s baseline; 50,000 `malloc(1000)` blocks, touched (`truth kind=mem-heap`, then `mark heap blocks= bytes=` with the `malloc_size` sum); 3 s; a 64 MB anonymous map touched once per page (`truth kind=mem-zerofill pages=`); 3 s; all freed; 4 s idle. Metrics export every 1 s.

| Scenario | Instrument (truth) | Table | Metric | Pass (per phone) |
| --- | --- | --- | --- | --- |
| `mem-vmtrace` | Virtual Memory Trace | `virtual-memory`, the app's rows | per export window, Δ(minor + major) minus rows in the window | ≥ 95 % of windows within max(2 faults, 1 %) |
| `mem-vmtrace` | injected + Virtual Memory Trace | `truth kind=mem-zerofill`; Zero Fill rows | Δminor across the touch minus pages | within 1 % |
| `mem-alloc` | Allocations | track detail Statistics, `All Heap Allocations` | last `process.memory.heap.usage` before the recording ends minus persistent bytes; same for allocations against the persistent count | relative error within 1 % (bytes and count) |
| `mem-alloc`, `mem-vmtrace` | injected | `mark heap` | heap Δ across the allocation minus the injected `malloc_size` sum and count | relative error within 3 % |
| `mem-vmtracker` | VM Tracker | track detail Regions Map | last `process.memory.virtual` minus Σ virtual size | relative error within 1 % |
| `mem-vmtracker` | VM Tracker | Regions Map | last `process.memory.compressed` minus Σ swapped size | within 4 MB |
| `mem-vmtracker` | Activity Monitor (phones) | `sysmon-process` phys_footprint | `process.memory.usage` minus the nearest sample, ≤ 1 s away | within 3 % |
| `mem-vmtracker` | VM Tracker | Regions Map | `process.memory.resident` against Σ resident; `process.memory.usage` against Σ (dirty + swapped) | reported only: VM Tracker counts shared and file-backed regions that the task counters charge differently (simulator: −80 % and −22 %) |

Simulator development runs (not the gate), 2026-12-16, iPhone 18 Pro Max simulator, iOS 27.0, Xcode 27.2: fault windows 46/46 exact; zero-fill 4096/4096 exact twice; heap end-state −0.05 % bytes and +0.18 % count against Allocations (n=2); heap Δ +0.8 to +1.1 % bytes and −0.1 to +2.0 % count (n=5); virtual −0.01 %; compressed 0 against 0. One `mem-alloc` run in four started too late under Allocations to run its scenario; such runs are re-run.

## n

5 runs per phone of each of `mem-vmtrace`, `mem-alloc` and `mem-vmtracker`. A failed run (no `sync` signposts) is re-run in place.

## Overhead and payload

Arms and scenario as in [memory-pressure.md](memory-pressure.md): `mem-tour` at the test SHA against `dev/instruments-memory-eval-base`, 5 runs per arm per phone, interleaved, metric export every 60 s.

| Budget | Pass |
| --- | --- |
| Main-thread share | ≤ +0.2 pp |
| App CPU | ≤ +0.01 cores |
| Footprint | ≤ +2 MB |
| Hangs, hitches | no increase |
| Payload | `/v1/metrics` bytes per export × exports per minute at the 60 s default ≤ 20 KB/min (simulator: 858 B per export, so 0.9 KB/min) |

Collection runs on the metric reader's thread, never the main thread: one `task_info`, one `getrusage` and one `malloc_zone_statistics` per export.

## Not covered: n/a in production

- **Leaks.** Finding leaks means suspending every thread and conservatively scanning all writable memory for references, as `leaks` does from outside the process. In-process that is a stop-the-world pause of hundreds of milliseconds or more (a hang), and suspending threads that hold the malloc lock can deadlock. Production stand-ins: heap growth from `process.memory.heap.*`, and MetricKit's memory-limit exits.
- **Allocations by stack or type.** Needs malloc stack logging, a debugging feature turned on by environment variable that multiplies malloc's cost. Totals are emitted; attribution is not.
- **VM Tracker per region.** Thousands of regions per process: unbounded cardinality. Totals are emitted.
- **Virtual Memory Trace per fault.** Stacks and addresses per fault need kernel tracing. Counts by minor and major are emitted.
