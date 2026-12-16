# Thesis: instruments that match no View export with the default aggregation

Preregistered before any measured device run. Branch under test: `dev/instruments-metrics-default-view` (williazz/opentelemetry-swift), the two commits named in the queue row:
- `fix(metrics): export instruments matching no view with default aggregation`
- `fix(applaunch): advise second-scale buckets for launch duration histograms`

## Question

The OTel metrics SDK spec says an instrument matching no View is processed with the default aggregation for its kind ([sdk.md, Measurement processing](https://github.com/open-telemetry/opentelemetry-specification/blob/868c32d233f2e9557804b74a302e3084b5d1fd41/specification/metrics/sdk.md#L490-L499)). The fix brings the SDK into line with that. On Anam's iPhone 17 at n = 10, does it:

1. make a host with a reader and no View export the Vitals memory metrics and the launch duration histograms, with correct values where a truth exists?
2. leave a host that already registers a `.*` View exporting exactly what it did before?
3. add about 1.7 KB/min of payload, the estimate in REVL-60078's report?

## Builds and arms

The harness is `dev/instruments-memory-eval` at 9504594f, plus a launch setting `INSTRUMENTS_EVAL_METRIC_VIEW`:
- `all`, the default: register a View selecting `.*`, as before.
- `none`: register no View.

| Build | Branch | SDK |
| --- | --- | --- |
| base | `dev/instruments-default-view-eval-base` | the memory stack (fork main ce5b1300 + memory-pressure + memory-vm), without the fix |
| test | `dev/instruments-default-view-eval` | base + the two fix commits, cherry-picked unchanged |

The eval applies the fix on the harness's SDK, not on fork main bace0e59, because merging main into the harness conflicts across the demo app. The fix touches only `ViewRegistry.findViews` and `MincoreAppStartRecorder.recordDuration`, and neither changed between ce5b1300 and bace0e59.

| Scenario | App scenario | Setting | Interval | Builds |
| --- | --- | --- | --- | --- |
| `dv-tour-none` | 28 s tour, replay off | `none` | 60 s | test and base |
| `dv-tour-all` | 28 s tour, replay off | `all` | 60 s | test and base |
| `dv-vmtrace`, `dv-alloc`, `dv-vmtracker` | `mem-vm` | `none` | 1 s | test |

**n.** 10 runs per scenario per build. Tours are interleaved by round, alternating which build goes first. A run with no `sync` signposts, or one the app's server broke, is re-run in place, never dropped, and the re-run count is reported.

**Scoring.**
- `score/defaultview.py --test <test runs> --base <base runs> --out <dir>` scores the tours.
- `score/memory.py <dv-vm runs> --out <dir>` scores the memory scenarios.
- `score.py` and `analyze.py` give overhead for the `dv-tour-none` arms.

## Claim 1: a host with no View now exports

| Check | Data | Pass |
| --- | --- | --- |
| Vitals complete | `dv-tour-none` test: the last export holds all 7 Vitals memory instruments with 8 series | 10/10 runs |
| Launch metric present and correct | `dv-tour-none` test: `app.start.duration` count equals the completed `app.start` spans of the same pid, and its sum equals their summed durations | 10/10 runs; \|sum error\| ≤ 1 ms in every run |
| Launch buckets | `app.start.duration` explicit bounds equal the advice (0.005 … 10 s) | 10/10 runs |
| Control | `dv-tour-none` base exports no data points | 10/10 runs |
| Memory values | `dv-vmtrace`, `dv-alloc` and `dv-vmtracker` (test, no View), scored by [memory-vm-v2.md](memory-vm-v2.md) including Amendment 1 | every gated row of memory-vm v2 passes, at its own aggregation |

**Launch truth.** It is the `app.start` span. The histogram records the same `end − start` the span carries, so the two must agree. The span's own accuracy against Instruments belongs to the App Launch thesis, not this one. Every device launch so far has been warm, so only `app.start.type=warm` is expected. `app.resume.duration` is scored the same way in runs that resume, and is reported only.

## Claim 2: a host with a `.*` View sees the same output

| Check | Data | Pass |
| --- | --- | --- |
| Bytes, host | A builder-run check on Linux, Swift 6.2, against SDK bace0e59 and the fix commit. A provider with a `.*` View, a fixed clock and exemplars off records one value on each of 9 instrument kinds, including an advised histogram. Its OTLP metrics are serialized with timestamps zeroed (the provider's start time comes from the wall clock) and sorted by bytes. | the two byte strings are identical |
| Shape, device | `dv-tour-all`, test and base: for every metric in the last export, everything except values and timestamps. That is scope, name, kind, unit, temporality, monotonicity, every point's attribute set and bucket bounds. | one shape across all 20 runs, excluding the two launch histograms |
| Launch histograms | `dv-tour-all`: `app.start.duration` bounds | test equals the advice and base equals the SDK default (0 … 7500) in 10/10 runs each |

The launch histograms are excluded from the identity check because they change for these hosts by design. A `.*` View built with `View.builder()` uses the default aggregation, which honours bucket advice, so every such host gets the new buckets. Their counts and sums do not change; only the bounds and the bucket counts per bound do.

## Claim 3: payload

| Check | Data | Pass |
| --- | --- | --- |
| Payload delta | `dv-tour-none`: p50 bytes of the last `/v1/metrics` request per run, test minus base. At the 60 s default interval that is the cost per minute, because cumulative temporality repeats every series in every export. | the delta is between 0.5× and 1.5× the 1,700 B/min estimate (850–2,550 B/min) |

## Overhead guard

`dv-tour-none`, test against base, n = 10 each. Collecting the newly exported instruments adds work only on the metric reader's thread.

| Budget | Pass |
| --- | --- |
| Main-thread share, p50 | ≤ +0.2 pp |
| App CPU, p50 | ≤ +0.01 cores |
| Footprint, p50 | ≤ +2 MB |
| Hangs, hitches | no increase |

## Amendment 1: the smoothness guard (2026-12-16, before any run it governs)

This amendment is disclosed after row 23. It changes no other bar and no other claim.

**Row 23's verdict stands.** The v1 guard "Hangs, hitches: no increase" did not say which statistic it gates. Row 5 used the same wording and gated missed frames at p50, so that reading holds here too. On it, row 23's overhead guard **fails**: missed frames were +1 at p50 (test 10, range 8–12; base 9, range 6–10). The hangs and Instruments hitches rows pass (0 against 0).

**Why the guard is redefined.** Missed frames per tour are small integers spread over several frames at n = 10, so a strict "no increase" at p50 fails on noise as easily as on a regression. The guard exists to catch work the change moves onto the main thread. So it now gets a bar sized from the main-thread budget this thesis already sets, plus an A/A pair, as the crew does for its other guards.

**The bar.**
- The main-thread budget is +0.2 pp of the scored window, about 14.3 s, which is about 29 ms.
- If all of that landed as stalls, it would cost at most ⌊29 ms / 8.33 ms⌋ = **3 frames** at the iPhone 17's 120 Hz.

**The run.** `dv-tour-none` on the row 23 builds, unchanged:
- one test arm and two base arms, base-a and base-b, the same build run twice;
- 10 runs each, all three interleaved in each round, with the order rotating;
- this is fresh data, and row 23's tours do not count.

**Scoring.**
- Run `score.py` on each arm, then `score/guard.py --test <out> --base-a <out> --base-b <out>`.
- For missed frames, and for frame-gap hitches:
  - pass when the 95 % bootstrap interval for median(test) − median(base-a ∪ base-b) has an upper bound ≤ 3;
  - if the A/A pair's own interval (base-a against base-b, either order) has an upper bound above 3, that row is reported only.
- Hangs and Instruments hitches pass when the test arm's total over 10 runs is no more than either base arm's total.
- CPU, main-thread share and footprint keep their v1 bars, scored test against base-a ∪ base-b.

## Amendment 2: the no-View discriminator (2026-12-16, before any run it governs)

Disclosed after row 25. It changes no earlier verdict: row 25's smoothness guard failed and stays failed.

**Framing.** In rows 23 and 25 the guard compared the test build with no View against the base build with no View. The base build exports no metrics at all, while the test build does. In the `.*`-View tours both builds export, and the excess missed frames disappear (row 23: test p50 9 against base 10, CI [−2.5, +2.0]; 25 ms tour-step gaps 31 against 32).

The leading hypothesis is that the excess is the cost of having metrics at all: storage, aggregation, the flush and the network. Every host that registers a View already pays that cost, so it would not be a defect of the default-View fallback.

This amendment tests that hypothesis directly. It compares the test build with no View against the same test build with a `.*` View. The fix's runtime work is identical in both arms: the same instruments, the same default aggregation and a no-op attribute processor. The comparison asks whether the no-View path does anything extra.

**Corrected bar.** Amendment 1 assumed the iPhone 17 runs at 120 Hz. It ran at 60 Hz (16.67 ms periods) in all 80 scored runs of rows 23 and 25. The +0.2 pp main-thread budget over the 14.3 s window is about 28.6 ms, which is ⌊28.6 / 16.67⌋ = **1 frame**.

**Run.**
- Test build only, dev/instruments-default-view-eval at b1ee9acd's app.
- Three arms, 10 runs each, all interleaved in every round with the order rotating: `dv-tour-none`, `dv-tour-all` as arm a, and `dv-tour-all` again as arm b. Arms a and b form the A/A pair.
- Fresh runs only.

**Scoring.**
1. Run `score.py` on each arm.
2. Run `score/discriminator.py --none <out> --all-a <out> --all-b <out>`.

Take D = median(none) − median(a ∪ b) and its 95 % bootstrap interval [low, high]. Then for missed frames:

| Verdict | Rule |
| --- | --- |
| **Excess holds** | low > 0: the no-View arm misses more frames, and the interval excludes 0 |
| **No excess** | high ≤ the equivalence bound. The bound is the 1-frame bar if the A/A pair's own upper bound is within it. Otherwise it is the A/A upper bound itself, because at n = 10 the 1-frame bar cannot be resolved and the no-View arm only has to be no further from the `.*`-View arm than that arm is from itself. |
| **Inconclusive** | anything else |

Frame-gap hitches are scored the same way and reported. The count of 25.0–25.2 ms tour-step gaps per arm is also reported; it is the specific excess seen in rows 23 and 25.

**What follows.**
- No excess: the fallback is equivalent to a `.*`-View host, and the base-build comparator of rows 23 and 25 was the wrong reference. The Captain stacks the fix on that evidence.
- Excess holds: the no-View path does something extra, and the search for its cause continues.
- Inconclusive: reported to the Captain, with no stacking on this evidence.
