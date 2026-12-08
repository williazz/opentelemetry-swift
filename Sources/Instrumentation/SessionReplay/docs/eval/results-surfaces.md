# Results: GPU surfaces in session replay, round 1 (REV-7491)

The preregistered rules fail, so nothing merges. Blurred snapshots cut surface-screen pixel diff on every app, but they cost more main-thread time than the guard allows. The new default path regresses two apps: its surface placeholders paint over content that the old SDK left to show through. The thesis is [thesis-surfaces.md](thesis-surfaces.md).

- **SDK:** `dev/session-replay-surfaces` 2b6ac1f5, against the baseline 750fb13b.
- **Viewer:** V1 `dev/session-replay-viewer-surfaces` 61a6e4bf, with OSM tiles.
- **Device:** Revyl iPhone 18 Pro Max simulator, iOS 27.0, 2026-12-08 06:45–13:00Z, seed 49749.
- **Units:** pixel diff is the median share of pixels that differ, in pp. Effects are differences of arm medians, with 95 % bootstrap CIs from 10,000 resamples of runs.

## Verdict by rule

1. **Default path (D − A): fails.**
   - **VLC:** D draws libVLC's GL view as a grey crossed `opengl` placeholder, where A left the black video showing. Surface diff is +69 pp, and the all-frames CI upper bound is +1.17 pp.
   - **GPX Tracker:** D draws `MKMapView` as a white `map` box, where A showed MapKit's beige land. All-frames diff is +7.1 pp [+4.0, +16.8].
   - **Organic Maps:** the all-frames CI upper bound is +0.59 pp, over the +0.5 pp limit.
   - **Swiftfin:** D fills the Metal video with its black background instead of A's grey placeholder, so surface diff falls 33 pp. Its n is 7, and its other-screen and lag CIs are wide.
2. **Blurred snapshots (B − A, fixture B − D): primary met, main-thread guard fails.**
   - The surface CI upper bound is below 0 on Organic Maps, VLC, Swiftfin and the fixture.
   - The main-thread share CI upper bound is above +0.5 pp on Organic Maps (+1.06), VLC (+0.68) and the fixture (+0.60).
   - Median bytes stay at or under 400 KB/min, with Organic Maps highest at 396.
3. **Map camera (GPX M − A): primary met, other-screen guard fails.** Map-screen diff is −11.8 pp [−20.6, −11.6]. The other-screen CI upper bound is +29.9 pp. The other screens are the Preferences and Files sheets, a few bimodal frames per run.
4. **Sharp snapshots (C):** reported in the tables, no claim.
5. **Viewer:** the new viewer minus the old one on A runs is within ±0.1 pp on every app: Organic Maps −0.05 [−0.05, −0.01], VLC 0.00, Swiftfin 0.00 [0.00, +0.12] and GPX 0.00. The viewer still does not merge, because neither rule 2 nor rule 3 passed.

## Validity

The thesis amendments define which runs count, and they were made blind to arm and outcome.

| App | Excluded runs | Reason |
| --- | --- | --- |
| Swiftfin | 21 (sw01–06, 08, 15, 19, 21, 22, 24–29, 32, 33, sx06; plus sw07) | Jellyfin's demo server returned 503, or the player never opened. |
| VLC | 4 (vl09, 11, 12, 16) | The "play stream" tap missed. |
| Organic Maps | 1 (om14) | A Revyl gateway 502. The batch reran it as om14r. |

- **Top-ups:** VLC and Swiftfin were topped up with seeds 49750 and 49751. Swiftfin still ends at A 7, B 9, C 8 and D 7. It was not topped up further, because rules 1 and 2 already fail on other apps.
- **Fixture:** OCR never reads the fixture's `AVPlayerLayer`, `SpriteKit`, `SceneKit` and `OpenGL ES` titles in any run, so the validity check skips those four screens.

## Per arm

| App | Arm | n | Surface pp | Other pp | All pp | Lag ms | Main-thread % | KB/min |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| fixture | B | 10 | 19.93 | — | 24.09 | -94.75 | 0.59 | 109 |
| fixture | C | 10 | 16.09 | — | 18.95 | -100.00 | 0.73 | 300 |
| fixture | D | 10 | 30.90 | 18.91 | 30.92 | -88.50 | 0.11 | 9 |
| organicmaps | A | 10 | 17.70 | 4.05 | 11.05 | 23.75 | 0.39 | 326 |
| organicmaps | B | 10 | 9.39 | 4.05 | 5.57 | 33.25 | 1.12 | 396 |
| organicmaps | C | 10 | 8.53 | 4.05 | 6.11 | 13.50 | 1.14 | 423 |
| organicmaps | D | 10 | 17.04 | 4.05 | 9.56 | 24.50 | 0.42 | 343 |
| vlc | A | 10 | 26.93 | 5.37 | 5.73 | -19.25 | 0.88 | 250 |
| vlc | B | 10 | 15.05 | 5.20 | 5.50 | -51.00 | 1.26 | 297 |
| vlc | C | 10 | 11.66 | 5.39 | 5.40 | -6.50 | 1.18 | 322 |
| vlc | D | 10 | 96.24 | 5.29 | 6.63 | -45.50 | 0.89 | 239 |
| swiftfin | A | 7 | 34.08 | 17.44 | 22.85 | 165.00 | 1.57 | 278 |
| swiftfin | B | 9 | 1.51 | 15.43 | 15.41 | 244.50 | 1.66 | 333 |
| swiftfin | C | 8 | 0.69 | 16.00 | 15.47 | 114.75 | 1.69 | 401 |
| swiftfin | D | 7 | 1.35 | 15.44 | 15.53 | 161.00 | 1.52 | 298 |
| gpx | A | 10 | 64.54 | 80.99 | 54.12 | -12.50 | 0.26 | 76 |
| gpx | B | 10 | 10.57 | 77.13 | 10.70 | 48.00 | 1.20 | 173 |
| gpx | D | 10 | 79.64 | 87.19 | 61.23 | -15.50 | 0.24 | 76 |
| gpx | M | 10 | 52.74 | 27.91 | 42.42 | -2.75 | 0.30 | 80 |

| App | Effect | Surface pp | Other pp | All pp | Lag ms | Main-thread pp | KB/min |
| --- | --- | --- | --- | --- | --- | --- | --- |
| fixture | B − D | -10.96 [-11.21, -9.60] | — | -6.83 [-8.41, -5.47] | -6.25 [-56.50, +43.50] | +0.48 [+0.33, +0.60] | +99.58 [+98.45, +104.23] |
| fixture | C − D | -14.81 [-16.84, -13.96] | — | -11.96 [-12.79, -9.97] | -11.50 [-112.00, +87.00] | +0.62 [+0.55, +0.76] | +290.26 [+281.86, +299.17] |
| organicmaps | D − A | -0.66 [-8.15, +6.15] | +0.00 [+0.00, +0.00] | -1.49 [-1.66, +0.59] | +0.75 [-38.50, +26.75] | +0.03 [-0.03, +0.08] | +17.11 [-27.38, +46.87] |
| organicmaps | B − A | -8.30 [-8.89, -0.83] | +0.00 [+0.00, +0.00] | -5.48 [-5.76, -3.49] | +9.50 [-31.50, +36.00] | +0.74 [+0.52, +1.06] | +69.98 [+9.54, +104.39] |
| organicmaps | C − A | -9.17 [-9.97, -2.68] | +0.00 [-0.01, +0.00] | -4.94 [-6.37, -2.64] | -10.25 [-36.75, +25.50] | +0.76 [+0.70, +0.91] | +96.90 [+52.75, +138.17] |
| vlc | D − A | +69.30 [+46.74, +70.10] | -0.08 [-0.91, +0.16] | +0.90 [-0.04, +1.17] | -26.25 [-66.50, +28.50] | +0.01 [-0.14, +0.21] | -10.77 [-29.32, +6.03] |
| vlc | B − A | -11.88 [-23.05, -1.50] | -0.17 [-0.50, +0.14] | -0.23 [-1.26, -0.04] | -31.75 [-78.50, +36.75] | +0.38 [+0.17, +0.68] | +46.56 [+29.05, +57.51] |
| vlc | C − A | -15.27 [-24.83, -1.86] | +0.02 [-0.46, +0.18] | -0.33 [-0.86, -0.08] | +12.75 [-38.25, +59.00] | +0.30 [+0.14, +0.49] | +71.81 [+49.21, +86.38] |
| swiftfin | D − A | -32.73 [-33.20, -25.23] | -2.00 [-5.74, +3.43] | -7.32 [-11.34, -2.82] | -4.00 [-98.50, +115.00] | -0.05 [-0.37, +0.26] | +19.48 [-62.80, +64.76] |
| swiftfin | B − A | -32.57 [-33.41, -30.23] | -2.01 [-2.71, +0.45] | -7.44 [-11.49, -5.65] | +79.50 [-14.00, +185.50] | +0.09 [-0.11, +0.32] | +54.38 [-54.04, +94.90] |
| swiftfin | C − A | -33.40 [-33.74, -31.16] | -1.44 [-2.64, +2.50] | -7.38 [-12.70, -5.90] | -50.25 [-113.00, +124.00] | +0.13 [-0.09, +0.37] | +123.17 [-3.52, +157.08] |
| gpx | D − A | +15.10 [+6.54, +21.13] | +6.20 [+2.29, +81.31] | +7.11 [+4.00, +16.80] | -3.00 [-88.50, +62.50] | -0.02 [-0.09, -0.00] | -0.25 [-7.84, +4.46] |
| gpx | M − A | -11.80 [-20.56, -11.56] | -53.08 [-53.92, +29.91] | -11.70 [-14.47, -10.76] | +9.75 [-91.50, +72.75] | +0.03 [-0.04, +0.06] | +3.53 [-4.51, +6.79] |
| gpx | B − A | -53.98 [-54.23, -50.70] | -3.86 [-14.22, +71.24] | -43.42 [-46.21, -42.46] | +60.50 [-12.75, +139.75] | +0.94 [+0.59, +1.29] | +96.57 [+82.83, +102.49] |

| App | New − old viewer on A, all frames pp (paired) |
| --- | --- |
| organicmaps | -0.05 [-0.05, -0.01], n = 10 |
| vlc | +0.00 [+0.00, +0.00], n = 10 |
| swiftfin | +0.00 [+0.00, +0.12], n = 7 |
| gpx | +0.00 [+0.00, +0.00], n = 10 |

## What it shows

- **Capture works on real apps.**
  - **VLC:** libVLC's `CAEAGLLayer` video is detected and snapshotted with real frames.
  - **Swiftfin:** libVLC's Metal view is snapshotted.
  - **Organic Maps:** its Metal map is snapshotted.
  - **GPX Tracker:** with `SESSION_REPLAY_MAPS=camera`, `MKMapView` records its camera on every map record.
  - **Fixture:** map cameras, `vd` playback, and Metal, SceneKit, SpriteKit and OpenGL snapshots are all recorded.
- **Snapshot cost is the blocker.** One `drawHierarchy` snapshot per surface per second costs 0.3 to 0.9 pp of main-thread share on these apps. Sentry's published figure is about 25 ms of main-thread time per full-screen capture.
- **The default-path regression is in the viewer, not on the wire.** A surface with no `bg` is drawn as an opaque grey box, and a map without a camera as its view's background. Viewer 93e14c98 leaves the first transparent and draws the second as land. It is untested against fresh runs.
