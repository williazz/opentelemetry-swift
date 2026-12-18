# MainGate

**MainGate** tests the integrated SDK at [main `44637e19`](https://github.com/williazz/opentelemetry-swift/tree/44637e1937c523ecda62619d84e108aef9dbf0fa) on one lab phone. This is a preregistration, not a device result.

```mermaid
flowchart LR
  S["Simulator and loss replays"] --> P["Unmeasured pilot"] --> T["135 paired tours"] --> N["Seal A/A"] --> F["150 fidelity runs"] --> V["Read R1–R5"]
  classDef a fill:#fff2cc,color:#000,stroke:#000
  classDef b fill:#cfe2f3,color:#000,stroke:#000
  classDef c fill:#f4cccc,color:#000,stroke:#000
  class S,P a
  class T,F b
  class N,V c
```

## Description

### Question and thesis

Does a single call or automatic installation preserve the telemetry of manual installation and stay inside budget both versus manual and versus no installation? Expect deterministic fidelity to pass. Expect some zero-margin frame comparisons to remain unresolved and the animated tour to exceed the SDK-off payload margin. This prediction follows simulator development captures, not phone data. No new SDK code, custom reader cadence, trace sampling, clipping or payload discount.

Use one signed Release binary for every arm. `manual` uses [Manual.swift](App/Manual.swift), `launcher` calls `start()` from the app delegate, `autostart` makes no start call, and `off` never configures a provider or module. `aa` repeats `manual` with identical arguments. All link the loader; off measures the cost of installation, not linking. The two agent arms alone receive an explicit endpoint. All installed arms have the same resource overrides, default processors with 5 s batching, modern signposts, a periodic 60 s meter reader and the agent's explicit catch-all View. All 15 available instrumentations run, including replay with default privacy, no session restoration, hangs while traced and jitter busy threshold `0.5`. Crash is disabled; the package's optional crash trait is not selected. An installed module is not evidence for unexercised callbacks.

### Runs and boundaries

[plan.py](plan.py) is the expected-input ledger, not a discovery pass. Each observation is one fresh process, not a new phone, reboot or guaranteed cold launch. One unmeasured tour per arm including off and A/A checks transport, permissions and trace shape. Stop on invalid pilot evidence. Use the lab's Xcode 27.2 build and 26.5 recorder on the single registered iPhone, plugged in and foreground, one trace at a time. Record phone OS, toolchain versions and executable hash. Keep the device awake and the local network permission granted. Do not pool other devices or revisions.

| Phase | Schedule | Observations |
|---|---|---:|
| Cost | 30 rounds of manual, launcher, autostart, off; second manual on odd rounds inside the shuffle | 135 |
| Fidelity | 10 rounds of all five scenarios; manual, launcher, autostart within each | 150 |

Python `Random(63541)` restarts per phase and shuffles scenarios, then arms within scenario. No concurrency, pauses for arm selection, early success or adaptive sample sizes. The app script is [Tour.swift](App/Tour.swift); the driver is [collect.py](collect.py). Times below are relative to scene setup. The start mark precedes installation inside the delegate. Startup here is delegate entry to scene setup; the separate SDK launch span starts earlier. Do not infer cache state.

| Scenario | Action and independent evidence | End / trace limit |
|---|---|---|
| `startup` | Launch to active scene; check launch phases, histogram and session | 11 / 21 s |
| `nav` | Four `setCurrent` transitions to `Page1`…`Page4`, at 2…5 s, marked in Instruments | 11 / 21 s |
| `network` | Four GETs at 1 s; require one server hit and one 256-byte success per ID | 11 / 21 s |
| `hang` | Block the main thread for 0.65 s at 1 s; Hangs and app markers must both observe it | 11 / 21 s |
| `tour` | 60 Hz display link animates a label; same transitions as `nav`. No forced flush. Observe the actual 60 s export and allow delivery through trace stop | 66 / 76 s |

Every installed arm emits steps 1 and 2 at 1 and 6 s (tour: 1 and 53 s). Only the four short scenarios request a flush at 8 s. Driver timeout is trace limit +120 s, export timeout 180 s/table. OS startup delay counts against the trace limit.

### Validity before scoring

`receipt.json` binds each scheduled cell, launched PID, executable hash, bundle, row counts and SHA-256 file inventory. Require one binary and unique signpost recordings. Require the `process-info`, `os-signpost`, `os-signpost-interval` (`OSSignpostIntervals` on newer tools) and `potential-hangs` tables. Tours also require `hitches`, `time-profile`, `sysmon-process`. No missing tables, missing rounds, unhashed inputs, empty exports in place of required observations, wrong PID, silent denominator changes or treating absent updates as zero. Explicitly exported zero-row Hangs/Hitches tables are valid in quiet runs. Require all scenario marks, one clock sync per mark with ≤2 ms spread, a 10–19 s or 65–73 s observation window, UIKit updates, and one Hangs interval covering the injected block to ±50 ms. Tours require ≥45 updates/s from step 1, both edges covered within 1 s, median period 15–18 ms, positive sample weights, ≥55 s main-sample coverage and ≥55 footprint samples. [truth.py](truth.py) defines the joins.

Every accepted POST must have its ordered protobuf file, byte count, digest and nonempty decoded batch. Require ≥2 trace and ≥2 log exports, exactly one metric export, and in tours both startup and steady trace/log windows. Require consecutive replay sequences from zero. Off expects no POST. Missing or corrupt evidence is **invalid**, never a pass. A required record missing from an intact stream fails its rule. Report missing SDK delivery even when no batch arrived; do not replace it as infrastructure.

No replacement for product loss, crash, unexpected result, slowness or noise. For a proven tooling outage (recorder/export error, locked phone, network permission or missing reference), archive the complete affected scenario-round across arms and repeat it once in its original order before continuing. At most three such blocks per phase. Keep originals and reasons outside the measured root. Otherwise stop and report invalid. Never replace an individual arm. A pilot or schema repair needs a recorded amendment before measurement.

### Decision rules

The executable contract is [contract.py](contract.py), not a set learned from manual runs. Require every deterministic check in every installed run, including cost tours. Report rates by arm, scenario and check. Do not promote a sparse event into the deterministic set after seeing the data.

1. **R1 — identity.** Match kind, instrumentation scope and name. Every run needs `app.start`, its `pre_init`, `app_init`, `scene_setup` and `render` children, `gate.step`, `gate.event`, `session.start`, `session.replay.snapshot`, `device.thermal`, `device.power`, `gate.steps`, `app.start.duration`, `process.memory.{usage,virtual,resident,compressed,heap.usage,heap.allocations}` and both `process.paging.faults` series. Add `app.navigation.complete` for nav/tour, `device.hang` for hang, `HTTP GET` for network and `device.activity`, `device.runloop`, `session.replay.mutation` for tour. Report `device.profile`, `app.jank`, `device.jitter`, `session.end`, memory pressure, network changes and non-tour replay mutations separately as counts and run presence. Unexpected identities fail.
2. **R2 — values, types, scope.** Each record carries the same resource within a process: `MainGate`, `1.0 (1)`, Swift SDK `3.0.0`, iOS/Darwin, installation, model, OS version and integer PID matching Instruments. Require an actual sampled session and the same nonempty ID on current-session logs and spans. Probe attributes are scenario string, step integer, `true` boolean, `0.25` double; log body `ready`. Check stamped thread, CPU, memory, network and user types. Verify sampled page names, HTTP method/status/body length, replay wireframe version/masking, thermal enum, power boolean and activity/runloop types. `gate.steps` is integer sum 3 by scenario. Vitals are integer sums, nonnegative (positive for non-compressed memory), faults split `minor`/`major`. Launch histogram count and bucket sum equal 1, launch type matches the span and sum agrees with elapsed span seconds to 10 µs. Dynamic counters are not independent accuracy claims.
3. **R3 — multiplicity.** Exact counts, not medians: one launch and each phase, one session start, both steps exactly once in logs and traces, one point per specified series, four unique routes/requests where scheduled, one injected hang, one activity/runloop window. Snapshots, mutations and initial thermal/power state require presence, not fixed rates.
4. **R4 — observation.** `Span` signpost interval counts match OTLP by name, including no SDK intervals when off. Require successful installation, completed startup straddling delegate entry and ending by step 1, step and page markers within 250 ms, ordered page sequence, HTTP ID set `1…4`, and hang start/end within 100 ms of app marks. Tour point times must be 58–66 s from the delegate mark. No claim of independent accuracy for data with only injected truth.
5. **R5 — overhead.** Compare launcher and autostart against manual and all three against off. Compute each run's main CPU **percentage points** and total CPU **cores** as summed Time Profiler sample weights divided by that run's delegate-to-done duration, multiplying main by 100. Take median Activity Monitor physical footprint in decimal MB. Count compressed POST bodies in decimal KB/min over that actual duration and separately from scene +6 s through done; assign each complete batch by its latest event, span end or point, including any late drain in the numerator. Count PID-specific Hangs, Instruments Hitches and UIKit update gaps >1.5 median periods separately; gaps use the steady animation from step 1. Gaps are not presentation hitches.

For each cost, use the arm median minus the comparator median. Resample whole paired rounds 10,000 times (`63541`), percentile 95% CI, type 7. Pass only if the upper endpoint is ≤`0.2` pp, `0.01` cores, `2` MB, `20` KB/min (both windows) or `0` added events respectively. First run the same estimator on the 15 interleaved A/A pairs. If either A/A endpoint in absolute value exceeds that metric's margin, that comparison is **unresolved**, never passed by widening the margin. A clean A/A but excessive treatment upper bound fails to clear the rule; it need not indicate an increase. Any invalid input voids the verdict. Otherwise a failure dominates unresolved; only all passes clear the gate.

## Examples

### Prepare the phone study

The lab operator builds from this branch, signs and installs one app, grants local network access and uses the same bundle ID throughout. The script refuses unregistered device IDs. Use a private lab interface reachable by the phone. Keep the capture directory private; never publish raw data.

```sh
cd Examples/MainGate
bash build.sh iphoneos iOS
python3 -m venv "$HOME/main-gate-env"
source "$HOME/main-gate-env/bin/activate"
pip install opentelemetry-proto==1.46.2
run() {
  python collect.py "$ROOT" --phase "$1" --device "$LAB_UDID" --bundle "$SIGNED_ID" \
    --app "$SIGNED_APP" --host "$LAB_HOST"
}
run pilot && python score.py "$ROOT" pilot
run cost && python score.py "$ROOT" aa > "$ROOT/aa.json"
run fidelity && python score.py "$ROOT" final > "$ROOT/verdict.json"
```

Run one line at a time. Stop for invalid evidence. The runner resumes by skipping complete receipt paths, not by silently excluding missing attempts. Do not inspect treatment data before sealing `aa.json`. The final scorer rechecks the A/A recordings and results. Return aggregate JSON only. Exit 1 denotes invalid, unresolved or failed; read the verdict.

### Amendment 1: serial export and diagnostic retention

2026-12-18, before any measured launch. The first unmeasured off tour on iOS 27.4 had `os-signpost` in the table of contents but no usable node with a schema in the export. [The original collector](https://github.com/williazz/opentelemetry-swift/blob/3dfa980cde6710385d700999e49a7f9306fb45bb/Examples/MainGate/collect.py#L103-L129) used four parallel exporters and deleted the trace. The cause is unconfirmed. One pilot is invalid, four were not attempted. None count toward the new block.

Export one table at a time. Keep the export bytes even on a missing node or schema. Keep all pilot traces and failed collection traces locally in private `$ROOT/.<cell>-*/gate.trace` directories, outside the scored cells. Remove the pilot trace directories after a valid pilot score and remove failed traces after diagnosis. Never publish them or use a diagnostic re-export for scoring.

After lab approval, archive the first block privately, choose a fresh root and restart all five pilots in the original order with the same installed binary. Stop on a failed or invalid pilot. No change to the app, scoring, evidence requirements, schedule, budgets or measured replacement policy.

### Amendment 2: classify recorder failures

2026-12-18, still before measurement. The [Amendment 1 collector](https://github.com/williazz/opentelemetry-swift/blob/b6c7067928f72e9cc36e12329075babd1a12f13e/Examples/MainGate/collect.py#L147-L169) timed out at 196 s on the first unmeasured off tour. No export started. The incomplete trace did not establish that launch or recording succeeded. One void, four pilots not attempted. Do not pool either invalid block with a fresh block.

On timeout or nonzero recorder exit, keep `recorder.json` beside the private trace. It records elapsed time, exit status, trace existence and counts of fixed progress and error phrases per output stream. No raw lines, command arguments or identifiers. “Launching process” indicates a request, not a successful launch. “Recording completed” or “Saving output file” indicates the recorder reached finalization. Missing or buffered output leaves the stage unknown. Never substitute these diagnostics for a scored trace.

Only after lab approval, use a fresh root and the same signed app for all five pilots in the original order. Stop on the first failed or invalid pilot. No automatic retry, timeout extension, new instrument, score change or change to the measured protocol.

### Recorder pin for both phases

2026-12-18, before the Amendment 2 pilot. Use **Xcode 27.3 and xctrace 27.3 (27C47)** for every recording and export on iOS 27.4 (24D5036h). This replaces only the 26.5 recorder in [Runs and boundaries](#runs-and-boundaries). Select the toolchain with `DEVELOPER_DIR` for the entire lab run, including resumes. Stop if it changes. Keep the installed Xcode 27.2 Release build.

Two 10 s Time Profiler controls on 26.5 timed out before launch. On 27.3 the same standalone control yielded 251 positive-weight samples over 9.859 s for one launched app process. No control or earlier pilot contributes to the study.

### Amendment 3: select the unfiltered signpost tables

2026-12-18, before measurement. The Amendment 2 off pilot timed out after a launch request. One void, four unattempted. After reconnecting the phone, a standalone 10 s full-instrument control recorded successfully. The [broad schema queries](https://github.com/williazz/opentelemetry-swift/blob/236d0a615c7e57be2711c6af30d219b2e82c43bb/Examples/MainGate/collect.py#L140-L167) returned overlapping tables. Two filtered event subsets each repeated all 14 gate and sync marks. Only the first node in each result carried a schema. Neither summing nor silently skipping nodes is valid.

On 27C47, append the following predicates to `/trace-toc/run[@number="1"]/data/table`. Select by metadata, never table position, row count or signal content.

| Table | Predicate |
|---|---|
| Events | `[@schema="os-signpost"][@target-pid="SINGLE"][not(@subsystem)][not(@category)]` |
| Intervals | `[@schema="OSSignpostIntervals"][contains(@swift-table,"categories: Set([])")][contains(@swift-table,"mustTargetAllProcesses: false")]` |

Require exactly one node with its own schema for each signpost export. Zero matches, ambiguous matches and missing schemas are invalid. `SINGLE` is a table selector, not a numeric PID. Keep the launched PID, mark, sync, UIKit, interval, OTLP and receipt checks unchanged. The off control does not prove SDK span delivery. Use a new root and rerun all five pilots in order with the same signed binary and pinned recorder. No change to timing, replacement rules, scores, budgets or the required evidence.

### Reproduce the offline checks

With the full fork history and `opentelemetry-proto` installed:

```sh
python replay_gates.py base
python replay_gates.py head
bash build.sh
python smoke.py "$SIMULATOR_UDID" "$HOME/gatepilot" tour:launcher
python replay.py "$HOME/gatepilot/tour:launcher"
```

The first two commands compare the historical dyld and jank functions. The last mutates a simulator capture in memory and injects synthetic control costs, not phone evidence. Run the [historical launcher replay](https://github.com/williazz/opentelemetry-swift/blob/89ad21184e166574b395098eb60d0205b6f5a621/Examples/InstrumentsEval/score/replay_launcher.py) separately.

## Specifications

[Agent lifecycle and processor order](https://github.com/williazz/opentelemetry-swift/blob/44637e1937c523ecda62619d84e108aef9dbf0fa/Sources/Agent/OpenTelemetryAgent/OpenTelemetryAgent.swift#L244-L283): “After the meter provider, which memory metrics register with”. [Reader](https://github.com/williazz/opentelemetry-swift/blob/44637e1937c523ecda62619d84e108aef9dbf0fa/Sources/Agent/OpenTelemetryAgent/AgentConfiguration.swift#L193-L206): `interval: TimeInterval = 60`. [Launcher baseline](https://github.com/williazz/opentelemetry-swift/blob/3cc3ab38e9d77735b7af52035ff4bb3c5ecc78f8/Examples/InstrumentsEval/theses/agent-launcher.md#rules): “the upper end of that CI stays at or under it”.

## Related

[Simulator precedence and mask study](simulator.md) · [Signal decoder](wire.py) · [Paired scorer](score.py)
