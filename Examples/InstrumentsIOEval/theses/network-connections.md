# Thesis: connection attributes on HTTP spans against Network Connections

Written and committed before the first measured run. Scored by `score/score.py net`. Branch under test: `dev/instruments-network-connections` at 47aa3dc2.

## Signal

`URLSessionInstrumentation` now reads each request's `URLSessionTaskMetrics`, which it previously discarded. It adds the request's last network transaction to the HTTP span:

- From upstream semconv: `network.peer.address`, `network.peer.port`, `network.local.port`, `network.protocol.name`/`version`, `network.transport`, `tls.protocol.name`/`version`, `http.request.size` and `http.response.size` (header plus body bytes on the wire).
- From the federated registry: `ios.network.connection.reused`, plus `ios.network.dns.duration`, `ios.network.connect.duration` and `ios.network.tls.duration` when the request opened the connection.

How each kind of task gets its metrics:

- A task on a delegate-less session gets a task delegate that implements only the metrics callback (iOS 15+).
- An async task's existing `AsyncTaskDelegate`, and the fallback `FakeDelegate`, now read the metrics too.
- A span whose completion handler runs before the metrics keeps its end time and is exported once the metrics arrive, or after 1 s.

## Truth

xctrace 27.2 `Network Connections`, device only: the simulator refuses it, and on a macOS VM it misses URLSession's flows.

- `network-connection-detected`: pid, local and remote address, kind, serial.
- `network-connection-update`: rx/tx bytes per serial, sampled each second.

A truth connection is a detected row for the app's pid with remote port 443.

## Scenario `net` (`Probe/NetWork.swift`)

- Six public HTTPS hosts, each fetched twice on a completion-handler session, so the second request reuses the first's connection.
- Three hosts fetched twice each on a delegate session.
- Three hosts fetched twice each with async `data(from:)`.
- 1.2 s apart, no URL cache. Every session stays open to the end, so each connection outlives one 1 Hz sample.

The phone needs internet access.

## Rules (n = 5 runs per phone; each phone must pass on its own)

1. Connection recall: at least 95 % of truth connections have a span with `ios.network.connection.reused` false whose `network.local.port` and `network.peer.address` equal the connection's local port and remote address (pooled).
2. Connection precision: at least 95 % of spans with `reused` false have a local port among the app's truth connections.
3. Reuse: at least 99 % of spans with `reused` true have a local port among the truth connections.
4. Coverage: at least 99 % of HTTP spans carry `network.local.port`, across all three session kinds.
5. Reported, not gated: truth rx bytes over the sum of `http.response.size` per connection (TLS records and handshakes make it > 1).

## Not covered

Interface per connection: URLSession's `isCellular`, `isExpensive` and `isConstrained` aren't added, because `network.connection.type` already comes from NetworkStatus. Device IP: `network.local.address` is left off as personal data. Sockets opened outside URLSession (Network.framework, BSD) aren't covered.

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
