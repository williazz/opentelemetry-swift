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

## Snapshot staleness (B3 − B2), fixture and Organic Maps

| Arm | Build | Launch settings |
| --- | --- | --- |
| B2 | 5092cac6 (round-2 builds) | `SESSION_REPLAY_SURFACES=blurred` |
| B3 | the fresh-snapshot head | `SESSION_REPLAY_SURFACES=blurred` |

- **Runs:** n = 10 per arm, seed 49780 for the fixture and 49790 for Organic Maps, scored with viewer 1efac3c7.
- **Reported effects, for the snapshot merge round:**
  - the fixture's surface-screen per-screen effect, with each surface screen also listed;
  - Organic Maps' `place` screen;
  - Organic Maps' surface-screen per-screen effect.
- **Guards, as in rule 2:** other screens ≤ +0.5 pp, lag ≤ +100 ms, ≤ 400 KB/min.
- **Not a merge gate:** snapshots stay unmerged until Billy approves.

## Predictions

- **GPX Tracker map, D3 − A:** within ±0.5 pp or better. The satellite hold goes from 93 % to near A's 65 %, and the standard-map frames don't change.
- **B3 − B2, Organic Maps `place`:** falls from about 51 % toward D's 9 %.
- **B3 − B2, fixture metal:** falls from 78 % toward D's 70 %.
- **B3 − B2, fixture sprite and scene:** may lose their round-2 gain, if they animate every frame.
