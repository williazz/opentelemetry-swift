# Thesis: motion models for the V1 viewer

Written before the measured scoring; the pilot runs are named below.

## Question

Do two opt-in V1 motion models, touch-driven scroll (`scroll`) and tap-timed transitions
(`transition`), make replayed motion follow the recording more closely than V1's tween, class by
class, without hurting pixel diff or time sync?

## Background

Billy: "scroll animations are not very smooth. can that be improved during replay?", widened to every
motion class. The before/after demo draws with V0's `frameAt`, which steps from record to record. V1
blends two records linearly when they are up to 450 ms apart, and otherwise eases in over the last
450 ms, with no knowledge of when the app moved. Since the capture-hole fix
(`8df1b284`), records arrive about every 100–250 ms during motion. In the pilot run `hnu34`, a
navigation push started 2–4 ms after the tap's lift-off, reached half way in about 120 ms and settled
by about 520 ms, while V1 started blending at the record before the tap, 50–200 ms early.

## Change

[`fb5aa19d`](https://github.com/williazz/opentelemetry-swift/commit/fb5aa19d) on
`dev/session-replay-viewer-motion` (on `dev/session-replay-viewer` `af96b27a`), with
`otel-session-replay render --motion scroll,transition`:
- `scroll`: between two frames, content that moves rigidly (three or more wireframes with the same
  offset and size) follows the finger of the drag moving it, then decelerates as `UIScrollView` does
  (0.998 of velocity kept per ms) from the release velocity, landing on the next frame's offset on
  time. Rows entering or leaving with it slide instead of fading.
- `transition`: when a tap lifts off before the next frame and that frame follows within 700 ms,
  the blend holds until lift-off, then follows a critically damped spring at 12 rad/s when content
  moves together (push, pop, sheet), or a 100 ms swap when it doesn't (tab switch).

Captured frames still show at their own times; only the path between them changes. Neither is on by
default.

## Arms

Paired on the same runs, with no device time: **`v1`**, the V1 tween (`af96b27a`, defaults), and
**`v1m`**, V1 with `--motion scroll,transition` (`fb5aa19d`). V0 step (`step`) is reported for
context and decides nothing.

Runs: round 3's `after` arm of the capture-hole study, 20 each on Wikipedia (`wku*`),
HackerNewsDemo (`hnu*`) and Wonderous (`wdu*`), SDK `921af84e` (`8df1b284` plus trace), builds
`3e8ed06f`, `5d4de99f` and `a86db515`. The ten `c0` runs each of IceCubes and Ignite from the gap
study (pre-fix SDK) are audited and reported, not deciding. Pilot runs used while building the models:
`hnu34` and `wku18`; they stay in.

## Metrics

From `eval/motion_audit.py` at [`e8f4088f`](https://github.com/williazz/opentelemetry-swift/commit/e8f4088f)
on `dev/session-replay-motion-audit`. Each scenario step is an event of the class
`eval/apps/motion-classes.json` gives it; its window starts at the step's action plus the measured
video latency. Per event and viewer:
- **Primary, progress error:** the mean |replay − recording| progress from the recording's first to
  last moving frame, 0 to 1. Progress is how far a frame is from the motion's first frame towards its
  last, by mean absolute grey-level difference at a third of the viewport's points.
- **Time sync:** |lag_ms|, when the replay reaches half its progress minus when the recording does.
- **Reported:** held share (recording moved, replay unchanged) and missed motion.
- **Pixel diff guard:** `motion_score.py` `pixel_diff_motion` per run, `--viewer v1` against
  `--viewer v1 --v1-arg=--motion --v1-arg=scroll,transition --v1-label v1m`, aligned by the
  touches+latency rescore.

Effect: the median over events of the paired difference `v1m − v1`, with a 95 % bootstrap CI that
resamples runs (10,000 resamples, seed 47900), since a run's events share its capture timing. No
means, no outlier removal. An event with no moving recording frame is dropped.

Targeted classes: scroll, back-swipe, paging, nav-push, nav-pop, sheet, tab, hero and fade, which a
tap or drag starts. Untargeted: launch, custom, keyboard and list-reload.

## Decision rule

Recommend `scroll,transition` as V1's default, which Billy decides, if all hold:
- **Smoothness:** pooled over targeted events, the progress-error effect's CI upper bound is below 0.
- **No class worse:** for each targeted class with at least 20 events, the progress-error effect's CI
  upper bound is at most +0.02.
- **Untargeted equivalence:** for each untargeted class with at least 20 events, the progress-error
  effect's CI lies within ±0.02.
- **Time sync:** for each targeted class with at least 20 events, the |lag_ms| effect's CI upper bound
  is at most +30 ms.
- **Pixel diff:** on each app, the `pixel_diff_motion` effect's CI lies within ±0.5 pp.

Otherwise keep them opt-in and report which part failed.

## Expected answer

1. **Tap transitions improve most.** nav-push, nav-pop and sheet |lag| fall from 50–200 ms to under
   30 ms, and progress error falls by 0.01–0.05.
2. **Tab switches improve.** V1 cross-fades over the whole record gap; the swap ends within 130 ms of
   lift-off, so progress error falls by over 0.05.
3. **Scroll barely moves.** Records arrive every 100–250 ms in a drag, so V1's linear blend already
   tracks it; the effect lies within −0.02 to 0.
4. **What the logs lack stays missing.** WKWebView article scrolls on Wikipedia and Flutter screens
   on Wonderous show no motion in any viewer, so their events score as missed in both arms.
5. **Fidelity holds.** Pixel diff effects within ±0.3 pp.
