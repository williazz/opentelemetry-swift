# Thesis: `device.memory.pressure` against Instruments

Preregistered before any measured run. Branch under test: `dev/instruments-memory-pressure` (williazz/opentelemetry-swift), first measured at the SHA named in the queue row. Harness: `dev/instruments-memory-eval`, which applies that branch to the eval app. Upstream issue: open-telemetry/opentelemetry-swift#1350, "actively capture high pressure events to memory".

## Question

Does Vitals report each memory warning the system delivers to the app as one `device.memory.pressure` event, on time, with the right level and source, and no others, on both iPhone 17s, within the overhead and payload budgets?

## What the branch emits

One log event per signal, scope `io.opentelemetry.vitals`, name `device.memory.pressure`:

| Signal | `device.memory.pressure.source` | `device.memory.pressure.level` |
| --- | --- | --- |
| UIKit `didReceiveMemoryWarningNotification` | `memory_warning` | `warning` |
| Dispatch memory pressure source, each level change | `system` | `warning`, `critical` or `normal` |

Each event carries `process.memory.usage` (phys_footprint) and, where the system sets a limit, `process.memory.available` (`os_proc_available_memory`), both read at the event.

## Truth table

xctrace 27.2 has no memory pressure instrument. Truth is the injected event, recorded by xctrace's os_signpost instrument, plus Activity Monitor for the memory values.

| Scenario | What the app does | Truth | Recipe (device) |
| --- | --- | --- | --- |
| `mem-warning` | 3 memory warnings 2 s apart, through UIKit's own `_performMemoryWarning` (the Debug menu's path, eval only), each inside a `truth kind=mem-warning` signpost | the `truth` intervals in `OSSignpostIntervals` | os_signpost, os_log, Thermal State, Activity Monitor |
| `mem-pressure` (phones only) | dirties memory in 32 MB steps until UIKit sends a real warning or less than 200 MB of the limit is left; holds 2 s; frees it | reported only: Activity Monitor (`sysmon-process`) phys_footprint at each event; the ramp's `mark ramp-end warned=` | same |

The `system` source is reported only: Dispatch's level has no independent record on the phones, and the simulated level (`kern.memorypressure_manual_trigger`, `memory_pressure -S`) reached no Dispatch source, not even a host process, on the Revyl Macs.

## Metrics and tolerances (per phone)

Scored by `score/memory.py` (`signal=pressure`).

| Metric | Definition | Pass |
| --- | --- | --- |
| Recall | injected warnings with a `memory_warning` event within 1 s, of all injected | 15/15 (Wilson 95% lower bound 0.80) |
| Precision | `memory_warning` events with no injected warning within 1 s | 0 |
| Timing | event timestamp minus the `truth` start, p95 of absolute error | ≤ 20 ms |
| Level | paired events with level `warning` | 15/15 |
| Real-pressure footprint (reported) | event `process.memory.usage` minus the nearest Activity Monitor sample (≤ 1 s away), relative | reported; expected within ±5 % |
| Real-pressure headroom (reported) | `process.memory.available` present on every phone event and falling across the ramp | reported |

Simulator development runs (not the gate), 2026-12-16, iPhone 18 Pro Max simulator, iOS 27.0: 12/12 detected, 0 false, timing error −0.20 to +0.33 ms.

## n

5 `mem-warning` runs per phone (15 injected warnings per phone), plus 3 `mem-pressure` runs per phone. A run with no `sync` signposts, or one the app's server broke, is re-run in place, never dropped.

## Overhead and payload

Arms: the eval app at the queue row's test SHA against the same app at the base SHA (`dev/instruments-memory-eval-base`: the same harness with the memory instrumentation reverted). Scenario `mem-tour` (the 28 s tour, replay off, metric export every 60 s, as the SDK defaults), 5 runs per arm per phone, interleaved.

| Budget | Measure | Pass |
| --- | --- | --- |
| Main-thread share | Time Profiler main-thread samples / wall time, test minus base, p50 | ≤ +0.2 pp |
| App CPU | Activity Monitor CPU, test minus base, p50 | ≤ +0.01 cores |
| Footprint | Activity Monitor phys_footprint p50, test minus base | ≤ +2 MB |
| Hangs, hitches | Hangs and Hitches rows, test minus base | no increase |
| Payload | `/v1/logs` bytes from `device.memory.pressure` in steady state (no pressure) | 0 B/min; ≤ 1 KB per event |

In steady state the branch adds one notification observer and one idle Dispatch source and reads nothing, so the expected overhead is zero within noise.

## Expected answer

15/15 per phone, 0 false, timing p95 under 5 ms; real ramps raise at least one `memory_warning` event per run, with headroom falling toward the limit; overhead within noise.
