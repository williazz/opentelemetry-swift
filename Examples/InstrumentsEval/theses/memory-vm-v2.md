# Thesis v2: Vitals memory metrics against Allocations, VM Tracker and Virtual Memory Trace

Preregistered before any v2 measured run. It replaces [memory-vm.md](memory-vm.md) (v1) for every run after this commit. v1 failed at queue row 6 on 2026-12-16 on a strict reading of two bars, and that verdict stands: v1 runs never count toward v2.

- Branch under test: `dev/instruments-memory-vm` (williazz/opentelemetry-swift), at the SHA named in the queue row.
- Harness: `dev/instruments-memory-eval` at this commit or later. Scored by `score/memory.py`, once per phone.

What changed from v1:

- Every bar now states how it aggregates over runs and pairs. v1 left this implicit except for fault windows.
- Two comparison procedures change, each because of a measurement mechanism described below. No tolerance changes.

## Question

Do Vitals' memory metrics report what Allocations, VM Tracker and Virtual Memory Trace record for the same process, on each iPhone 17, within the overhead and payload budgets?

## What the branch emits

Unchanged from v1. The instruments are in scope `io.opentelemetry.vitals`. Each is asynchronous and read at each collection:

- `process.memory.usage`
- `process.memory.virtual`
- `process.paging.faults` {`system.paging.fault.type`}
- `process.memory.resident`
- `process.memory.compressed`
- `process.memory.heap.usage`
- `process.memory.heap.allocations`

## Truth table and bars (per phone)

The `mem-vm` scenario is unchanged from v1. Metrics export every 1 s.

| Scenario | Truth | Metric | Aggregation and pass |
| --- | --- | --- | --- |
| `mem-vmtrace` | Virtual Memory Trace, the app's `virtual-memory` rows | per export window, Δ(minor + major) minus rows in the window | ≥ 95 % of all windows within max(2 faults, 1 %) |
| `mem-vmtrace` | injected `truth kind=mem-zerofill pages=` | Δminor across the touch minus pages | every run within 1 % |
| `mem-alloc`, `mem-vmtrace` | injected `mark heap blocks= bytes=` | heap Δ across the allocation minus the injected `malloc_size` sum and count | every run within 3 % (bytes and count) |
| `mem-alloc` | Allocations, Statistics detail, `All Heap Allocations` persistent bytes and count | **end state against the median truth** (below): each run's last `process.memory.heap.usage` and `.allocations` minus the median of the phone's truth reads | every run within 1 % of the median (bytes and count), **and** at most one run's own truth more than 1 % from the median |
| `mem-vmtracker` | VM Tracker, Regions Map detail, Σ virtual size | end state against the median truth: last `process.memory.virtual` | every run within 1 % of the median, and at most one truth outlier at 1 % |
| `mem-vmtracker` | VM Tracker, Regions Map, Σ swapped size | end state against the median truth: last `process.memory.compressed` | every run within 4 MB of the median |
| `mem-vmtracker` | Activity Monitor `sysmon-process` phys_footprint, nearest sample ≤ 1 s away | **steady pairs only** (below): `process.memory.usage` minus the sample | ≥ 95 % of steady pairs within 3 %, and at least 30 steady pairs; edge pairs are reported |
| `mem-vmtracker` | VM Tracker Regions Map | `process.memory.resident` against Σ resident; `process.memory.usage` against Σ (dirty + swapped) | reported only, as in v1 |

`memory.py` prints the following rows:

- `*_vs_median_truth`: each run's SDK reading against the median truth.
- `*_truth_vs_median`: each run's truth against the median truth.
- `usage_vs_footprint` steps `steady` and `edge`.

Every row prints `within 1%` and `within 3%` counts.

### End state against the median truth

**Mechanism.** The two sides of the end-state comparison are read at different moments:

- Allocations and VM Tracker read the process's persistent heap and regions once, when the recording stops.
- The SDK's last reading is the last metric export the server received. That export comes before the stop by at least part of an export interval. On a device, xctrace also keeps recording while the app goes idle after `done`.

Any allocation or mapping that is alive at the stop but made after the last export is therefore charged to that run's truth and never to the SDK. Examples are a networking buffer or a lazily created cache.

**Why the median works.** The scenario frees everything it allocated and then idles, so its end state is the same in every run up to small noise. The median of the phone's truth reads is a reference that one such late allocation cannot move.

- Comparing each run's SDK reading against that median still fails an SDK outlier, because every run is held to 1 %.
- The second condition, at most one truth outlier, fails the bar if late allocations are common rather than rare. At that point the median is no reference and the comparison measures the harness, not the SDK.

### Steady pairs for Activity Monitor

**Mechanism.** An SDK reading and its nearest Activity Monitor sample can be up to 1 s apart. The scenario changes footprint in three steps of tens of megabytes, each taking milliseconds:

- the heap allocation (`truth kind=mem-heap`)
- the zero-fill touch (`truth kind=mem-zerofill`)
- the free (`truth kind=mem-free`)

A pair whose two readings fall on opposite sides of a step compares two different memory states, so its error is the step size, not an SDK error.

Activity Monitor samples at about 1 Hz, and a row's timestamp need not be the instant its value was read. So a pair counts as an **edge** pair when any `mem-*` truth interval's start or end lies within 1 s of the interval between its two readings. All other pairs are **steady**. Edge pairs are reported, never gated.

The remaining 5 % allowance covers Activity Monitor's own sampling jitter. The 30-pair floor keeps the bar from passing on a handful of pairs.

## Amendment 1: windows outside the recording (2026-12-16, before any row 21 run)

This is a disclosed harness amendment. No bar changes.

**Defect.** \`mem-vmtrace\` records with \`--time-limit 24s\`. At the limit, xctrace stops every instrument, then kills the app about a second later. Until it dies, the app keeps exporting metrics, so its last one or two fault windows end after the recording has stopped. Virtual Memory Trace cannot have rows there.

Row 18 shows the effect. In all 5 runs the TOC duration was 24.68–24.70 s with end reason "Time limit reached", and every exported table ends there. Each run's last fault window was 24.8–25.8 s. Those windows compare the SDK against a recording that did not exist.

**Why scoring rather than the time limit.** Extending the limit cannot fix this, because the app exports until it is killed and the kill always follows the stop. Stopping the app's exports early would change the app, and the n = 10 verdict combines row 18 with row 21. So the app stays identical, and \`score/memory.py\` scores only windows the recording covers:
- It reads the recording's duration from the TOC summary of \`toc.xml\`.
- A fault window that ends after that duration is printed as \`window_faults\` step \`no_truth\`. It is neither a miss nor a pass and is excluded from the ≥ 95 % bar.
- The gate is \`window_faults\` with an empty step.

**Applies to:** every v2 run, including row 18, which is re-scored with this rule. Its result reports how many windows are no-truth and how many remain.

## n

5 fresh runs per phone of each of `mem-vmtrace`, `mem-alloc` and `mem-vmtracker`, under one queue row. A run with no `sync` signposts never ran its scenario: re-run it in place, never drop it, and report the count.

## Overhead and payload

Unchanged from v1. The arms are `mem-tour` at the test SHA against `dev/instruments-memory-eval-base`, 5 runs per arm per phone, interleaved, with metric export every 60 s.

| Budget | Pass |
| --- | --- |
| Main-thread share | p50 test − base ≤ +0.2 pp |
| App CPU | p50 test − base ≤ +0.01 cores |
| Footprint | p50 test − base ≤ +2 MB |
| Hangs, hitches | no increase |
| Payload | `/v1/metrics` bytes per export × exports per minute at 60 s ≤ 20 KB/min |

Queue row 5 measured these arms on 2026-12-16. Its test build (eval 26774db8) already contained this branch at 53b0719b, and v2 changes only scoring files, not the app. So the row 5 arms count for v2 while the branch under test is still 53b0719b. At any other SDK SHA, re-run them.

## Not covered: n/a in production

Unchanged from v1. Leaks, Allocations by stack or type, VM Tracker per region, and Virtual Memory Trace per fault are out of scope; the reasons are in [memory-vm.md](memory-vm.md).
