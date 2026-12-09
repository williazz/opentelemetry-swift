# Thesis: GPU surfaces in session replay, round 2 (REV-7491)

This was written before any round-2 run. Round 1 is in [results-surfaces.md](results-surfaces.md), and it failed. This round follows the Captain's ruling of 2026-12-08 13:37Z.

## What changed since round 1

- **Default path:** `dev/session-replay-surfaces` dd5a9a5f. It sends labelled placeholders, `mp` when `privacy.maps = .camera`, and `vd`. The snapshot code moved to its own branch.
- **Viewer:** `dev/session-replay-viewer-surfaces` 93e14c98, which replaces 61a6e4bf.
  - A GPU surface with no `bg` is left transparent.
  - A map without a camera is drawn as land.
- **Snapshots:** `dev/session-replay-surface-snapshots` 5092cac6, which builds on the default path. Snapshots are now event-driven:
  - A surface is snapshotted once it has been on screen for 1 s.
  - It is snapshotted again only after the key window's screen name changes.
  - It is never snapshotted sooner than `surfaceSnapshotInterval` after the last one. That interval is now 2 s.
  - Snapshots stay opt-in: `privacy.surfaces` plus `images = .content`.
- **Baseline:** `dev/session-replay` 750fb13b, unchanged.

## Arms

Every run uses the eval profile (`--masking none --images content`, touches on) on a Revyl iPhone 18 Pro Max simulator. Each arm gets n = 10 valid runs. `drive/batch.py` interleaves the arms with seed 49752 and adds top-ups from seed 49753 on.

| Arm | Build | Launch settings |
| --- | --- | --- |
| A | 750fb13b (round-1 builds) | eval profile |
| D | dd5a9a5f | eval profile |
| M | dd5a9a5f | `SESSION_REPLAY_MAPS=camera` (GPX Tracker only) |
| B | 5092cac6 | `SESSION_REPLAY_SURFACES=blurred` |

- **Organic Maps, VLC and Swiftfin:** arms A, D and B.
- **GPX Tracker:** arms A, D, M and B.
- **Fixture:** arms D and B. It needs the new API, so it has no A arm.

## Metrics

- **Pixel diff:** as in round 1. V1 is 93e14c98, at 30 fps with OSM tiles, and the first 1.5 s after each step is left out. Surface screens are the same as round 1. GPX Tracker's is `map`.
- **Per-screen effects:** for each screen label s in a set, take the median of each arm's per-run medians on s, then subtract base from treatment. The effect is the median of those differences across the set's screens. A 95 % bootstrap CI resamples runs within each arm 10,000 times.
- **Surface-screen per-screen pixel diff:** the per-screen effect over surface screens.
- **Other-screen per-screen pixel diff:** the per-screen effect over every other screen.
- **Other metrics:** all-frames pixel diff, lag, and bytes per minute are as in round 1.
- **Cloud main-thread share:** reported, not gated. REVL-49686's A/A round showed that n = 20 on cloud simulators fails this metric on noise alone.
- **Same-Mac snapshot cost:** the SessionReplaySurfaces fixture at 5092cac6, built once.
  - It runs on one Revyl Mac and one iPhone 18 Pro Max simulator, with `SURFACES_TOUR=metal,video.layer,sprite,scene,opengl` and `SURFACES_AUTO=6`.
  - Its two arms are `SESSION_REPLAY_SURFACES=placeholder` (base) and `=blurred` (fix), with `SESSION_REPLAY_IMAGES=content`.
  - Ten runs per arm, ABAB-interleaved, 40 s each.
  - The measure is main-thread share, the last record's `st[1]` over the record span.

## Validity

A run is valid when the recording shows each of its scenario's surface screens on at least 2 s of samples, by the OCR `video_label` in `frames.csv`. The check skips screens that OCR reads in no run of the app, which are the fixture's `video.layer`, `sprite`, `scene` and `opengl`. Invalid runs are replaced and listed.

## Decision rules

1. **Default path (D − A), on Organic Maps, VLC, Swiftfin and GPX Tracker.** Passes when, on every app:
   - The surface-screen per-screen CI upper bound is ≤ +0.5 pp, meaning no regression.
   - The other-screen per-screen CI upper bound is ≤ +0.5 pp.
   - The all-frames CI upper bound is ≤ +0.5 pp.
   - The lag CI upper bound is ≤ +100 ms.
   - The median bytes per minute of D is ≤ 1.10× A's.

   When rule 1 and rule 5 pass, the SDK default path merges onto `dev/session-replay` and the viewer merges onto `dev/session-replay-viewer`, per CREW.md. This is infrastructure that the map camera and snapshots build on.
2. **Snapshots (B − A, and fixture B − D).**
   - **Primary:** the surface-screen per-screen CI upper bound is < 0 on at least 3 of Organic Maps, VLC, Swiftfin and the fixture.
   - **Guards, on every app:** other-screen per-screen CI upper bound ≤ +0.5 pp, lag CI upper bound ≤ +100 ms, and median bytes per minute ≤ 400 KB/min.
   - **Blocker:** on the same-Mac benchmark, fix − base main-thread share above +0.5 pp, with a 95 % CI that excludes 0, blocks.
   - **When it passes:** the numbers and design go to the Captain for Billy. Nothing merges.
3. **Map camera (M − A, GPX Tracker).** The map-screen per-screen CI upper bound is < 0, with rule 2's guards. It is reported, and it backs the opt-in.
4. **Viewer (rule 5).** On A runs, 93e14c98's all-frames pixel diff minus the old viewer's (2f430817), paired by run, has a CI within ±0.1 pp on every app.

## Predictions

- **D − A:** within ±0.5 pp on Organic Maps, VLC and GPX Tracker, now that placeholders without a background draw nothing. Swiftfin improves by about 30 pp on its player, as in round 1.
- **B − A:**
  - Surface diff falls on every app, but by less than in round 1, because each surface is snapshotted once per screen.
  - Video and moving maps gain the least, because a still frame goes stale.
  - The same-Mac cost is below +0.3 pp.
- **M − A, GPX Tracker:** about −10 pp, as in round 1.
