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
