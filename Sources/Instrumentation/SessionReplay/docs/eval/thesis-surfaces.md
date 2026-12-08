# Thesis: GPU surfaces in session replay (REV-7491)

Written before the first measured run. The SDK under test is `dev/session-replay-surfaces`
2b6ac1f5; the baseline is `dev/session-replay` 750fb13b.

**Amended 06:41Z, before any measured run finished.** A one-run pilot of the fixture on a Mac
simulator, where every screen but one is a surface, measured blurred snapshots at 2 per second at
0.73 % main-thread share against 0.11 % with placeholders, and 326 KB/min against 23 KB/min. The
default `surfaceSnapshotInterval` became 1 s (2b6ac1f5), the first fixture batch on f94085db was
cancelled with four runs unfinished, and the bytes guard dropped its "≤ 2× A" part, which any
image-bearing opt-in fails on a screen that is all surface; the 400 KB/min ceiling stays.

**Amended 07:25Z, after the batches ran and before any arm comparison.** Some runs never reached
their surface screen for reasons outside the SDK: Jellyfin's demo server returned 503 for the first
11 of Swiftfin's 40 runs (06:50–07:12Z, arms A ×3, B ×3, C ×3, D ×2), and in some VLC runs the
"play stream" tap left the app on the stream screen. Such a run is invalid, decided blind to arm
and to pixel diff: a run is valid when, for each of its scenario's surface screens, the recording
carries that screen's `video_label` (`score_run.py` `frames.csv`, OCR anchors) on at least 2 s of
samples. (Amended 12:55Z, after validity was computed and before any arm comparison was read: a
surface screen whose label OCR finds on ≥ 2 s in no run of its app, in any arm, is not checked.
OCR never reads the fixture's `AVPlayerLayer`, `SpriteKit`, `SceneKit` and `OpenGL ES` titles, so
those four fail in 30 of 30 runs of every arm; every other checked screen passes in ≥ 36 of 40.)
Invalid runs are replaced by top-up batches with seeds 49750 onward until every arm has
10 valid runs, and every run, valid or not, is listed in the results.

## Question

Does replay get closer to the recording when it draws GPU surfaces (maps, video, Metal, OpenGL ES,
SpriteKit, SceneKit) from a recorded map camera or a rate-limited, blurred screen snapshot, instead
of a grey placeholder, at an acceptable main-thread and wire cost? And does the new default path
(labelled placeholders with the surface's background, no opt-ins) leave everything else unchanged?

## Arms

Every arm runs the app's eval scenario on a Revyl iPhone 18 Pro Max simulator with the eval
profile (`--masking none --images content`, touches on), n = 10 per arm, arms interleaved by
`drive/batch.py` with a logged seed.

| Arm | SDK | Launch settings |
| --- | --- | --- |
| A | 750fb13b | eval profile |
| D | 2b6ac1f5 | eval profile |
| B | 2b6ac1f5 | `SESSION_REPLAY_SURFACES=blurred` |
| C | 2b6ac1f5 | `SESSION_REPLAY_SURFACES=content` |
| M | 2b6ac1f5 | `SESSION_REPLAY_MAPS=camera` (MapKit app only) |

Apps: Organic Maps, VLC and Swiftfin (A, D, B, C); the MapKit app added by this work (A, D, M, B);
the `SessionReplaySurfaces` fixture, which needs the new API, so its baseline is D (D, B and C, with
`SESSION_REPLAY_MAPS=camera` in B and C).

## Metrics

Pixel diff is pixelmatch's share of differing pixels between the recording and the replay drawn by
the V1 viewer (`dev/session-replay-viewer-surfaces`, OSM raster tiles for map cameras) at the same
aligned time, from `motion_score.py --viewer v1` at 30 fps. Every arm is scored with the same viewer.
Per run:

- **Surface-screen pixel diff (primary):** the median over frames whose scenario step is a surface
  screen, leaving out the first 1.5 s after each step. Surface screens are fixed here: Organic Maps
  `location-prompt`, `location-disabled`, `map`, `search`, `results`, `place`, `menu`; VLC `player`,
  `options`; Swiftfin `player`; fixture every screen but `draw`; the MapKit app its map screens,
  named in its README before its first measured run.
- **Other-screen pixel diff (guard):** the same over every other step.
- **All-frames pixel diff (guard for D):** the median over all frames.
- **Lag (guard):** `score_run.py`'s median screen-transition lag.
- **Main-thread share (guard):** the last record's cumulative walk µs (`st[1]`) over the session's
  record span.
- **Wire bytes per minute (guard):** body bytes of all replay records over the record span.

Effects are the difference of arm medians with a 95 % bootstrap CI (10,000 resamples of runs).

## Decision rules

1. **Default path (D − A), each of Organic Maps, VLC, Swiftfin and the MapKit app.** Pass when the CI
   upper bound is at most +0.5 pp for all-frames and other-screen pixel diff, at most +100 ms for lag
   and at most +0.3 pp for main-thread share, and the median bytes per minute of D is at most 1.10×
   A's.
2. **Blurred snapshots (B − A; fixture B − D).** Kept when the surface-screen pixel diff CI upper
   bound is below 0 on at least three of Organic Maps, VLC, Swiftfin and the fixture, with, on every
   app: other-screen pixel diff CI upper ≤ +0.5 pp, lag CI upper ≤ +100 ms, main-thread share CI
   upper ≤ +0.5 pp, and median bytes per minute ≤ 400 KB/min.
3. **Map camera (M − A on the MapKit app; fixture map screens B − D).** Kept when the MapKit app's
   map-screen pixel diff CI upper bound is below 0, with rule 2's guards.
4. **Sharp snapshots (C).** Reported, no claim.
5. **Viewer.** On A runs, the new viewer's all-frames pixel diff minus the old viewer's
   (`dev/session-replay-viewer` 2f430817), paired by run, has a CI within ±0.1 pp.

The SDK change merges onto `dev/session-replay` only if rules 1 and 2 pass; the viewer merges onto
`dev/session-replay-viewer` only if rule 5 passes and rule 2 or 3 does.

## Predictions

- D − A: within ±0.2 pp everywhere; VLC's player stays black.
- B − A, surface screens: Organic Maps −6 pp, VLC −12 pp, Swiftfin −10 pp, fixture −20 pp. The
  blurred map loses its labels, so Organic Maps' text recall does not move.
- M − A, map screens: −5 pp. OSM's style differs from Apple's, so the gain is smaller than a snapshot's
  would be in shape, larger in motion.
- Main-thread share: B + 0.1 to + 0.4 pp on surface-heavy runs; `drawHierarchy` costs 1–4 ms per
  snapshot at 1 per second.
- Bytes: B about 1.3× A; C about 3× A on video screens.
