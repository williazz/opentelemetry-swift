# Thesis: motion capture on by default (walksOnChange, capturesAnimations, samplesScrolling)

Preregistered 2026-12-09, before batch `wmd` and before the same-Mac benchmark it governs. Nothing here changes after the first measured run. It answers the Captain's ruling of 2026-12-09 09:07Z on the three motion switches: "run the decisive round. Preregister it first, with all three on against the current head, n ≥ 10 per arm, inside the 1-slot cap." Gates follow that ruling and CREW.md.

## Background

[5d6030de](https://github.com/williazz/opentelemetry-swift/commit/5d6030deceba4efc03e23242a71c18683ee196df) turned the three switches off after the gap experiment ([thesis-gap.md](thesis-gap.md)) kept none of them: motion edge SSIM rose with a CI excluding 0 on two of five apps. Billy's rule of 2026-12-09 is to ship on by default with no flag unless a flag is truly needed. This round decides between the two outcomes the Captain allowed:

- **Pass:** default all three on and remove the switches.
- **Fail:** delete the switches and their code.
- **Only bytes/min fails:** the numbers go to the Captain, who decides.

## Change

The initialiser defaults of `walksOnChange`, `capturesAnimations` and `samplesScrolling` in `SessionReplayConfig` go from `false` to `true`; the README follows. No other SDK code changes. The wire is unchanged: `an` and `ss` already exist, and viewers that ignore them keep working.

## Arms and batch

| Arm | Build | Role |
| --- | --- | --- |
| `m0` | Wikipedia with `dev/session-replay` [1b4acc4c](https://github.com/williazz/opentelemetry-swift/commit/1b4acc4c) | control, switches off |
| `m0a` | the `m0` build | A/A twin of `m0` |
| `m1` | Wikipedia with the head of `dev/session-replay-motion-default` that carries this file | change, switches on |

- Each build: `eval/apps/wikipedia/apply.sh <app> <sdk sha>`, then `revyl build --build-profile replay`. Build ids go in the result.
- 14 runs per arm, 42 in all, interleaved by `drive/batch.py --seed 51700 --workers 1 --prefix wmd`, scenario `scenario-wikipedia.json`, default launch settings. A failed run is retried once by `batch.py`; runs still failing are listed. If an arm keeps fewer than 10 scored runs, the round is void and reported, not judged.
- One Revyl session or build at a time (the priority hold).

## Scoring

Every run is scored on one machine with one scorer: the otel-swift checkout at `dev/session-replay-motion-audit` 0b9104f8, plus `eval/untouched_lag.py` from this commit, rendered by the `v1ai` renderer (viewer core 61553381, which plays `an` and `ss`), with `OTEL_SESSION_REPLAY_ASSETS` set to the asset store of earlier rounds. Steps per run: `score_run.py`, `motion_score.py --viewer v1 --v1-label v1ai`, `untouched_lag.py --label v1ai`. Record metrics come from the logs: bytes/min (snapshot, mutation and resource bodies), walks and main-thread milliseconds (each record's cumulative `st`), and Data & Privacy title time.

Effects are the median of `m1` per-run values minus the median of `m0`'s, with a 95 % bootstrap CI (10,000 resamples, seed 49101). Bytes/min is the ratio of medians.

### Untouched-change lag

An *untouched onset* is the first recording sample marked changed in `motion-v1ai.csv` after at least 300 ms unchanged, at least 1,000 ms after the last touch, with no touch in the next 2,000 ms: a change the app made on its own, such as the explore feed or an article arriving from the network. For each onset, over the replay from 300 ms before to 2,000 ms after, the lag is the shift in whole 30 fps samples, from −500 to +1,500 ms, that minimises the mean absolute RGB difference between the replay and the recording, both at a fifth of the point size below the status bar. A run's value is the median over its onsets. A pilot rescore of six `wal` runs (`wal01`–`wal06`, an earlier round's control and change on the same app) found 4 to 8 onsets per run, with per-run medians of 33 to 183 ms. The constants were set before that pilot and not changed after it.

### Per-screen motion pixel diff

Per run and per screen, the mean pixel diff over motion samples (`motion == 1` in `motion-v1ai.csv`) whose nearest recording frame is labelled that screen, for welcome, privacy, languages, topics, explore, search, results and article. A run's value is the mean over the screens it shows, each screen weighted equally.

## Gates

1. **Primary**, either one passes: untouched-change lag, CI upper below 0; or per-screen motion pixel diff, CI upper below 0. Each primary is tested at one-sided 2.5 %, so the chance that either passes by luck is at most 5 %.
2. **Per-screen guards:** each screen's `m1` − `m0` effect, CI upper at most +0.5 pp.
3. **Bytes/min:** ratio of medians `m1` / `m0` at most 1.20.
4. **Same-Mac benchmark:** `WalkBenchmarkTests` (40 SwiftUI pages, 8 walks each, `SessionReplayConfig()` defaults) on one Revyl Mac and one iPhone 18 Pro simulator, 1b4acc4c against the `m1` SDK, 10 runs each, alternating which goes first. A run's value is its mean walk time. A ratio of means above 1.10 with a CI excluding 1 blocks. Each arm's median p99 walk time is reported. A one-pair probe on 2026-12-09, run only to test the script, gave 1.15 (p99 5.7 → 9.1 ms); it is excluded.
5. **Lag:** the existing screen-transition lag p50, CI upper below +100 ms.
6. **Title loss:** runs that never show the Data & Privacy title before the next tap; `m1` may not exceed `m0` at Fisher one-sided α = 0.1.

### A/A calibration

The same statistics are computed for `m0a` − `m0` first, before any `m1` comparison is looked at. A screen whose A/A CI upper exceeds +0.5 pp is reported-only in gate 2, and gate 5 is reported-only if its A/A upper exceeds +100 ms. The A/A arm runs inside the batch, interleaved, rather than as an earlier batch: its noise then matches the guard round's exactly, and the rule above is mechanical, so seeing `m1` can't change which guards stand.

### Host-speed exclusion

A run whose mean main-thread milliseconds per walk exceeds 1.5 × its own arm's median is excluded from every gate. Earlier rounds used the batch median; `walksOnChange` changes when walks happen and may move the per-walk cost of every `m1` run, so a batch-wide cut would exclude by arm. Exclusions are listed with their values, and the result is also reported without them.

### Verdict

- **Pass:** a primary passes and every guard passes or is reported-only.
- **Bytes only:** a primary passes and only gate 3 fails. The numbers go to the Captain.
- **Fail:** otherwise.

## Reported, not gated

Per-screen effects of both primaries; onsets per run; walks per minute; main-thread ms per minute and per walk on the cloud simulators; the A/A effect on every statistic; and the result without the host-speed exclusion.

## Analysis scripts

Kept outside the repository and fixed by hash before the first run:

| Script | SHA-256 |
| --- | --- |
| `gate_wmd.py` (gates above) | `c9f9e24e4c2ef865b7689135731882d63c19bf848701a9db4abb25e951a9339a` |
| `metrics_wmd.py` (record metrics) | `9183d9f90938cebe72e532080e678b91c5dad86d48063b732ddb811a0a2b1059` |
| `budget-an/metrics.py` (used by `metrics_wmd.py`) | `a43a7af05180119df01bf213656e2129130530746108dfa45ed790543b7589f3` |
| `bench_wmd.sh` (gate 4) | `59de9db7ad78f69eb21d8e155b1362b1c1d6ebf2299eefedfcdffd123797e4cc` |
| `WalkBenchmarkTests.swift` (gate 4) | `d3b7ddcb88f67a138e93619456e2a0d169cd611c97d2412388107d9b8614b8a6` |
