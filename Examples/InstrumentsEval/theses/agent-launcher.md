# Thesis: OpenTelemetryAgent emits what manual installs emit

Preregistered before any measured run (REVL-60451). Pilot runs (round 0, `--measured 0`) only check the harness and don't count.

## Question

Does an app started through `OpenTelemetryAgent.start()`, or through `OpenTelemetryAgentAutoStart` with no Swift call at all, emit the same telemetry as the same app wired by hand, at no measurable cost?

## Arms

All three arms run the same `HackerNewsDemo` sources and scenarios, configured identically. The configuration is the Info.plist `OpenTelemetry` document, which states in declarative form what `Telemetry.start()` builds by hand for the eval: the same resource, OTLP/HTTP batch exporters for traces and logs and no meter provider. The app-hang options are symbol names, hangs while traced and a jitter busy rate of 0.5. Every module the eval installs is on, and Core Data, audio and Core ML are off, because the eval app doesn't install them.

| Arm | Build | Launch | Starts telemetry |
| --- | --- | --- | --- |
| `manual` | default (`OTEL_AGENT_AUTOSTART=NO`) | `EVAL_AGENT_ARM` unset | `Telemetry.start()`, by hand, as today |
| `launcher` | the same binary as `manual` | `EVAL_AGENT_ARM=launcher` | `OpenTelemetryAgent.start()` |
| `autostart` | `OTEL_AGENT_AUTOSTART=YES` | `EVAL_AGENT_ARM=autostart` (label only) | nothing in Swift; auto-start at `didFinishLaunching` |

All arms set `EVAL_SIGNPOST=modern`, because the agent uses `OSSignposterIntegration`.

## Scenarios and n

- **Simulator.** Development evidence. The scenarios are `hang, anr, jitter, nav, network, retry, cpu, memory, signpost, crash, launch-cold, launch-warm, bgfg, tour-on`. There are 3 measured rounds, with seeds 11, 12 and 13. Every arm runs each round with the round's seed, and the order of the arms rotates from round to round.
- **Device gate (lab, Anam's iPhone 17).** There are 10 rounds of `--only tour-on,hang,nav,network,launch-cold`. The arms are `manual` and `launcher`, which share the binary. They are interleaved, and the order alternates.

## Rules

Each rule compares one agent arm against `manual` on the same platform. `score/agent_equivalence.py` computes rules R1–R5.

1. **R1, signal set.** For each scenario, take the set of `(kind, scope, name)` present in every run of an arm. That set is identical between the arms.
2. **R2, schema.** For each `(kind, scope, name)` in that set, take the attribute keys present in every run of the arm. Those keys are identical between the arms, and so are the resource attribute keys. Keys that depend on the moment are left out: battery, network subtype and carrier, and error and exception fields.
3. **R3, counts.** For each `(kind, scope, name)`, the agent arm's per-run count p50 lies within the manual arm's [min − 1, max + 1].
4. **R4, accuracy against Instruments.** For every signal and scenario in `detection.csv`, the agent arm's Wilson 95 % recall interval overlaps the manual arm's. Timing errors in `master.csv` are reported side by side but don't gate.
5. **R5, overhead.** Overhead is measured on the `tour-on` scenario, gated on the device and reported on the simulator. It is the agent-arm median minus the manual-arm median, with a bootstrap 95 % CI. For each budget below, the upper end of that CI stays at or under it:
   - main-thread CPU: +0.056 s per 28 s tour, which is 0.2 percentage points
   - app CPU: +0.01 cores
   - footprint p50: +2 MB
   - payload: +20 KB/min
   - hangs and hitches: no added count, p50

   These are the budgets in `plans/instruments-parity.md`, applied to the launcher as a whole rather than to a single instrumentation.

Pass means every rule passes. A rule that fails is reported with its rows, and nothing is re-run to make it pass. Re-run a run in place only when the harness's existing validity rules void it (no `sync`, a crash outside `crash`, or a Cloudflare or tunnel failure), and report each such re-run.

## Expected answer

R1–R4 pass. The launcher builds the same processors in the same order, and every module's own install guard and defaults apply. On R5, the only added work is parsing one small configuration at launch, so the expected difference is about zero.
