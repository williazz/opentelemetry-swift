# InstrumentsEval

**`Examples/InstrumentsEval`** scores the OpenTelemetry Swift instrumentations in `HackerNewsDemo` against Apple Instruments: each scenario runs once under `xctrace record` beside an OTLP collector, and the scorer pairs every OTel event with the event Instruments recorded.

```mermaid
flowchart LR
  round["mac/round.py<br/>seeded scenario order"] --> run["mac/run.py<br/>one scenario"]
  run --> xctrace["xctrace record<br/>Time Profiler, Hangs, os_signpost"]
  run --> app["HackerNewsDemo<br/>-INSTRUMENTS_EVAL &lt;scenario&gt;"]
  app -->|OTLP/HTTP| fault["fault server :4400<br/>logs requests, injects 503/429"]
  fault --> collector["otelcol :4318<br/>file exporter"]
  xctrace --> tables["tables/*.xml"]
  collector --> otlp["otlp-*.jsonl"]
  tables --> score["score/score.py<br/>pairs.csv, metrics.csv, runs.csv"]
  otlp --> score
  score --> analyze["score/analyze.py<br/>detection.csv, master.csv, effects.csv"]
```

## Syntax

```sh
# On a Mac with Xcode, from this directory:
EVAL_COMPUTER=<name> python3 mac/round.py --round <n> --seed <seed> --out <runs dir> [--only a,b] [--measured 0|1]
python3 mac/run.py --scenario <id> --round <n> --seq <s> --seed <seed> --udid <simulator> --app <HackerNewsDemo.app> --out <runs dir> [--crash-type <type>] [--measured 0|1]

# Anywhere with Python 3.9+, after copying the runs dir:
python3 score/score.py <runs dir>... --out <score dir>
python3 score/analyze.py <score dir> [--measured 1]
```

### Parameters

- `--round`
  - : Round number. A round runs every scenario in `scenarios.json` once; round 0 is the pilot.
- `--seed`
  - : Seeds the scenario order. The app derives its own seed (hang durations, CPU phases) from round and position.
- `--out`
  - : Directory that receives one `r<round>-<seq>-<scenario>/` folder per run and `schedule.jsonl`.
- `--only` Optional
  - : Comma-separated scenario ids to run instead of all.
- `--measured` Optional
  - : `1` (default) marks runs for analysis; `0` marks pilot runs, which `analyze.py --measured 1` ignores.
- `--crash-type` Optional
  - : One of `bad-access`, `force-unwrap`, `ns-exception`, `fatal-error`, `stack-overflow`. `round.py` rotates it by round.
- `EVAL_COMPUTER` Optional
  - : Environment variable recorded in `run.json` to name the Mac.
- `EVAL_DROP_TRACE` Optional
  - : Environment variable; when set, `run.py` deletes `run.trace` after exporting its tables.

### Return value

Each run folder holds `run.json` (scenario, clocks, app SHA-256, host CPUs), `tables/` (exported xctrace tables), `otlp-traces.jsonl`, `otlp-logs.jsonl`, `otlp-metrics.jsonl`, `server.jsonl` (fault server log), and where the scenario needs them `footprint.jsonl` and `crash.ips`.

## Description

The app side lives in `Examples/HackerNewsDemo/HackerNewsDemo/InstrumentsEvalScenario.swift`. Launch arguments select the scenario (`-INSTRUMENTS_EVAL <id>`), the instrumentation arm (`-INSTRUMENTS_EVAL_ARM on|noreplay|off`), the seed and the OTLP endpoint; `xctrace record --launch` drops `--env`, so settings travel as arguments that the app reads from `UserDefaults`.

The app writes Points of Interest signposts under the subsystem `io.opentelemetry.instruments-eval`: `sync` events carry the app's wall-clock nanoseconds, `truth` intervals bracket every injected event, and `mark` events label scenario steps. The scorer maps xctrace's trace-relative times to wall time with the median offset of the `sync` events.

Ground truth on the simulator:

| Signal | Truth |
| --- | --- |
| Hangs | `potential-hangs` (Hangs instrument) |
| Launch, resume | `com.apple.app_launch_measurement` signposts, recorded with `--all-processes` |
| Frames | UIKit `UpdateSequence` and Core Animation `Commit` signposts |
| CPU | `time-profile` samples |
| Signposts | `os-signpost` |
| HTTP | the fault server log |
| Memory | `footprint` phys_footprint, sampled every 0.25 s |
| Crash | the simulator's `.ips` report |

`score/stats.py` reports p50 with a distribution-free order-statistic confidence interval, p95, min, max, Wilson intervals for proportions, and a percentile bootstrap (seed 1353) for differences of medians. It reports no means.

## Examples

### Run one pilot round of two scenarios

```sh
EVAL_COMPUTER=mac-1 python3 mac/round.py --round 0 --seed 2 --out ~/eval/pilot --only hang,network --measured 0
python3 score/score.py ~/eval/pilot --out /tmp/score
python3 score/analyze.py /tmp/score --measured 0
```

`/tmp/score/master.csv` then holds one row per signal and metric, for example `hang,start_err_ms,...` with the p50 start error of matched hangs.

## Specifications

- [`thesis.md`](thesis.md): the preregistered question, expected answer and analysis plan.
- `man xctrace` (Xcode 27.2): `record`, `export` and their options.

## Compatibility

| Component | Tested |
| --- | --- |
| Xcode and xctrace | 27.2 |
| macOS | 26.6.2 (Apple M5 Pro, virtual) |
| Simulator | iPhone 18 Pro Max, iOS 27.0 |
| OpenTelemetry Collector | 0.160.0 (`otelcol`, downloaded by `run.py`) |
| Python | 3.9 (Xcode's) on the Mac, 3.12 for scoring |

`Hitches`, `Core Animation FPS`, `Network Connections`, `Power Profiler`, `Activity Monitor` and the CPU counter instruments refuse the simulator, and `HTTP Traffic` records nothing there, so those signals need a real device.

## Related

- [`Examples/HackerNewsDemo`](../HackerNewsDemo)
- [`Scripts/compare-app-launch-accuracy.py`](../../Scripts/compare-app-launch-accuracy.py)
