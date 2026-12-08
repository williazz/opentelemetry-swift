# Thesis: GPU surfaces in session replay, round 3 (REV-7491)

This was written before any round-3 run. It follows the Captain's ruling of 2026-12-08 17:38Z on [round 2](results-surfaces-r2.md).

## What changed since round 2

- **Map camera merged on its own:** rule 3 passed, so `privacy.maps = .camera` was split out as 6fa248fa and merged separately from the default path.
- **Default path:** `dev/session-replay-surfaces-r3` 568ed109.
  - It is round 2's default path (dd5a9a5f), merged with the current `dev/session-replay` and the map camera.
  - A map placeholder now always sends `mp.ty` (and `mp.dk`). It sends `mp.c` and `mp.span` only under `.camera`. The wire shape was agreed with REVL-47768.
  - `mp` is still dropped where text is masked.
- **Viewer:** `dev/session-replay-viewer-surfaces` 1efac3c7.
  - A map without `c` is filled by `ty`: `#736b5c` (the mean of GPX Tracker's satellite frames) for `satellite` and `hybrid`, and land or dark land otherwise.
  - It draws no tiles and no grid.
- **Snapshots:** `dev/session-replay-surface-snapshots-fresh`, built on 568ed109. A surface's snapshot is dropped once:
  - its content changes: a Metal drawable is presented, a map's region or type changes, or a video plays; or
  - opaque views drawn above it cover at least half of it.

  It is snapshotted again once it has held still for 1 s, and no sooner than 2 s after the last snapshot. The branch head is recorded with the results.

## Rule 1 rerun, default path (D3 − A), GPX Tracker

| Arm | Build | Launch settings |
| --- | --- | --- |
| A | 750fb13b (round-1 build 0a1443cc) | eval profile |
| D3 | 568ed109 | eval profile |

- **Runs:** n = 10 valid runs per arm, interleaved by `drive/batch.py` with seed 49760. Top-ups use seeds from 49761 on.
- **Concurrency:** at most 2 Revyl sessions at once.
- **Metrics:** the same as round 2, scored with viewer 1efac3c7. The surface screen is `map`.
- **Validity:** round 2's rule applies.
- **Passes when:**
  - the surface-screen per-screen CI upper bound is ≤ +0.5 pp;
  - the other-screen per-screen CI upper bound is ≤ +0.5 pp;
  - the all-frames CI upper bound is ≤ +0.5 pp;
  - the lag CI upper bound is ≤ +100 ms;
  - D3's median bytes per minute is ≤ 1.10× A's.

**Swiftfin lag.** Swiftfin failed round 2's rule 1 only on lag: CI upper bound +167 ms at n = 8/10. REVL-49686 is running a Swiftfin A/A under its amendment 4.
- If that A/A shows that the lag guard can't resolve ±100 ms at this n, Swiftfin's lag is reported, not gated.
- Otherwise Swiftfin reruns D3 − A under rule 1 at n = 10 per arm, seed 49770.

Organic Maps and VLC passed rule 1 in round 2 and have no MapKit view, so they are not rerun.

**When rule 1 passes on GPX Tracker, and Swiftfin passes or is reported:**
- the default path merges onto `dev/session-replay`, per CREW.md;
- viewer 1efac3c7 is already on `dev/session-replay-viewer` with the map camera.

## Snapshot staleness (withdrawn)

Withdrawn before any run. Billy ruled at 18:02Z that the SDK sends logs only, never pixel snapshots, so `privacy.surfaces` won't merge and no staleness measurement is needed. The branches stay as a record.

## Predictions

- **GPX Tracker map, D3 − A:** within ±0.5 pp or better. The satellite hold goes from 93 % to near A's 65 %, and the standard-map frames don't change.

## Amendment 2: fixed scripted windows, fresh GPX Tracker and Swiftfin runs (Captain's ruling, 2026-12-08 22:02Z)

Written after round 3's GPX Tracker rule-1 rerun failed ([results](results-surfaces-r3.md)) and before any amendment-2 run. That round's verdict stands; its runs are not re-scored as a verdict.

**Why.** Every scenario step already has a fixed scripted wait, but three stretches of a run aren't scripted, and their length varies from run to run:

- the time an action takes to execute, 0.6–4 s;
- the time spent waiting for an element (Swiftfin's Connect button, up to 20 s);
- everything after the last step's wait: the flush and the recording's tail, which ran 11–45 s.

Per-screen medians counted all three, so a run with a longer tail weighed its last screen more. In round 3, four A runs had tails of 30–45 s on the standard map.

**Scripted windows.** Step *i* counts from max(*t*ᵢ + 1.5 s, *done*ᵢ) until *done*ᵢ + *wait*ᵢ, where *wait*ᵢ is the scenario's wait for that step. Frames outside every window are left out of the per-screen and all-frames pixel diff. Lag, bytes per minute and main-thread share are computed as before. The script is [`analyze_capped.py`](../../../../../Examples/SessionReplayPlayer/eval/apps/surfaces/analyze_capped.py); `analyze_surfaces.py` is round 2's analysis, unchanged. Disclosure: the window rule was written first and then run once on round 3's GPX data, as a check that the script executes. That run gave a map effect of −6.8 pp [−7.2, −3.8]. It is not a verdict.

**Scenarios,** committed with this amendment under `Examples/SessionReplayPlayer/eval/apps/`:

- GPX Tracker: `gpxtracker/scenario-gpxtracker.json`, unchanged from round 3. Every step is a fixed wait.
- Swiftfin: `swiftfin/scenario-swiftfin.json`, round 2's scenario plus REVL-49686's Connect wait and single retry (56598b95, cherry-picked into `drive/run.py`). A retried tap's first attempt is left out of the windows.

**Runs.**

| App | Arms | Builds | Seed |
| --- | --- | --- | --- |
| GPX Tracker | A, D3 | 0a1443cc, f3c0e4f3 (568ed109) | 49800 |
| Swiftfin | A, D3 | 7ea5ad5c, D3 built from 568ed109 | 49770 |

- n = 10 valid runs per arm, interleaved by `drive/batch.py`. Top-ups use the next seeds.
- Round 2's validity rule applies, with every run scored by viewer 1efac3c7.
- At most 2 Revyl sessions or builds at once.

**Rule 1, on each app,** D3 − A in scripted windows:

- surface per-screen CI upper ≤ +0.5 pp, where the surface screen is `map` on GPX Tracker and `player` on Swiftfin;
- other-screen per-screen CI upper ≤ +0.5 pp;
- all-frames CI upper ≤ +0.5 pp;
- lag CI upper ≤ +100 ms; REVL-49686's Swiftfin A/A resolved at +36 ms, so lag is gated on both apps;
- D3's median bytes per minute ≤ 1.10× A's.

**When both apps pass,** the default path merges onto `dev/session-replay` per CREW.md.
