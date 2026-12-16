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

# On a USB-connected iPhone:
python3 mac/round.py --device --udid <iPhone> --app <Release-iphoneos/HackerNewsDemo.app> [--bundle-id <id>] [--host <ip>] --round <n> --seed <seed> --out <runs dir>
bash mac/survey.sh --device <iPhone> <bundle id> <out dir> <host ip>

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
- `--device` Optional
  - : `--udid` names a USB-connected iPhone. `round.py` installs `--app` with `devicectl`, adds the scenarios marked `device_only` and records each scenario with its `device_recipe`.
- `--bundle-id` Optional
  - : Bundle identifier the app was built with (default `io.opentelemetry.HackerNewsDemo`). Build with `PRODUCT_BUNDLE_IDENTIFIER=<id>` when another team's app holds the default on the phone.
- `--host` Optional
  - : Address of the Mac as the app reaches it. `round.py` defaults to the Mac's 169.254/16 address on the iPhone's USB link, which needs no Wi-Fi once the app's Local Network prompt is allowed.
- `--crash-type` Optional
  - : One of `bad-access`, `force-unwrap`, `ns-exception`, `fatal-error`, `stack-overflow`. `round.py` rotates it by round.
- `EVAL_COMPUTER` Optional
  - : Environment variable recorded in `run.json` to name the Mac.
- `EVAL_DROP_TRACE` Optional
  - : Environment variable; when set, `run.py` deletes `run.trace` after exporting its tables.
- `EVAL_HOME` Optional
  - : Environment variable; directory that caches the collector (default `~/eval`).
- `EVAL_COLLECTOR_PORT` Optional
  - : Environment variable; the collector's port when something else listens on 4318.
- `EVAL_SERVER_PORT` Optional
  - : Environment variable; the fault server's port (default 4400). Give each phone its own, with its
    own `EVAL_COLLECTOR_PORT`, to run two phones from one Mac at once.

### Return value

Each run folder holds `run.json` (scenario, clocks, app SHA-256, host CPUs; on a device also `target`, model, iOS version, the UDID's SHA-256 and the phone's CPUs), `tables/` (exported xctrace tables), `otlp-traces.jsonl`, `otlp-logs.jsonl`, `otlp-metrics.jsonl`, `server.jsonl` (fault server log), and where the scenario needs them `footprint.jsonl` and `crash.ips`.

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

Ground truth on a device adds the instruments the simulator refuses. Each scenario's `device_recipe` in `scenarios.json` names its instruments; `report/device-survey.tsv` lists what every instrument recorded on the phone.

| Signal | Truth on a device |
| --- | --- |
| Launch | as on the simulator, plus the App Launch template's `life-cycle-period` (`launch-*-applaunch`, which xctrace launches itself) |
| Frames | as on the simulator, plus `Hitches` (`hitches`, `hitches-updates`) and `Core Animation FPS` (`jitter-fps`) |
| HTTP | the fault server log and `HTTP Traffic`'s `com-apple-cfnetwork-task-intervals`; `Network Connections` counts connections |
| Memory | `Activity Monitor`'s `sysmon-process` phys_footprint, about once a second |
| Crash | the phone's `.ips`, copied with `devicectl device copy from --domain-type systemCrashLogs` |
| Energy | `Power Profiler`'s `ProcessSubsystemPowerImpact` (`tour-power`) |
| Thermal | `Thermal State` in every recipe |

On a device, `devicectl` replaces `simctl`: a cold launch installs the app over itself instead of uninstalling it, because an uninstall resets the Local Network permission and its prompt blocks exports until someone taps Allow.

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
| Device | iPhone 16 Pro Max (iPhone17,2), iOS 27.2.1, over USB, from a MacBook Pro (Mac17,2) on macOS 27.2.1 |
| OpenTelemetry Collector | 0.160.0 (`otelcol`, downloaded by `run.py`) |
| Python | 3.9 (Xcode's) on the Mac, 3.12 for scoring |

`Hitches`, `Core Animation FPS`, `Network Connections`, `Power Profiler`, `Activity Monitor` and the CPU counter instruments refuse the simulator, and `HTTP Traffic` records nothing there, so those signals need a real device. On the device every one of them records except `CPU Counters`, which fails with "No counting mode selected" without a template that sets one, and `VM Tracker`, which exports no table.

## Related

- [`Examples/HackerNewsDemo`](../HackerNewsDemo)
- [`Scripts/compare-app-launch-accuracy.py`](../../Scripts/compare-app-launch-accuracy.py)
