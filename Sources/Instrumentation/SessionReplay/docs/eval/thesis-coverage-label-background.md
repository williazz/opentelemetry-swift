# Thesis: label backgrounds in replay (REV-7480, fix 5 of 5)

Written before the measured runs.

## Defect and cause

The REVL-49686 coverage audit confirmed at n = 10 that the coloured labels on the `UIView.transition`
flip card (rank 5) and the nested `UIStackView` chips replay without their fill. Likely cause:
`UILabel` paints `backgroundColor` into its own backing store, so the layer's `backgroundColor`,
which `drawShape` reads, is empty.

## Change

- **SDK** (`dev/session-replay-fix-label-background`, stacked on fix 4): `drawShape` uses
  `UILabel.backgroundColor` when the layer's background is not visible. No wire change.
- **Viewer**: unchanged.

## Arms and runs

- **Coverage app**: `base` = the coverage app on `dev/session-replay` after fix 4 merges; `new` =
  the same plus this change, both scored with that head's viewer. Tour `cl5`:
  uikit.graphics.animation, uikit.collections.stackview, uikit.text.label, uikit.text.label-layout,
  uikit.images.color, uikit.graphics.layer, swiftui.text.layout, swiftui.navigation.toolbar.
  10 runs per arm, interleaved, content arm, iPhone 18 Pro Max, iOS 27.0.
- **Guard apps**: Wikipedia, Swiftfin and Pocket Casts, each built on the fix-4 head (`base`) and
  this change (`new`), 10 runs per arm, interleaved, scored with the same viewer.

## Metrics

From `score_coverage.py` and `eval/coverage/compare_fix.py` (coverage app), `score_run.py` and
`motion_score.py` (apps).

- **Primary**: per run, the median region pixel diff over the rows whose component holds a label with
  its own background: `UIView.transition`, `UIStackView`.
- **Guard, coverage app**: per run, the median region pixel diff over every other row in the tour.
- **Guards, apps**: per run, session median pixel diff; `score_run.py` lag p50; main-thread ms per
  minute and replay bytes per minute from the cost block.

## Decision rule

Effects are differences of per-arm medians (new minus base) with 95 % bootstrap CIs (10,000
resamples). Merge if all hold:

1. Primary: CI upper bound below 0.
2. Coverage guard: CI upper bound ≤ +0.5 pp.
3. Each app's session pixel diff: CI upper bound ≤ +0.5 pp.
4. Each app's lag p50: CI upper bound ≤ +100 ms.
5. Each app's main-thread ms per minute: CI upper bound ≤ +10 % of the base median, or +5 ms/min,
   whichever is larger.

Bytes per minute are reported, not gated: the change fills a colour field labels already have.

## Predictions

The primary falls: the flip card and chip fills appear. If the cause is wrong (the layer background
is set, and the loss is elsewhere), the primary does not move and the change is not merged. Plain
labels with a clear background are unchanged, so the guards move within noise.

## Revision (before its re-run)

The first shape of the change (a shape wireframe behind each such label) failed the capture-cost gate
of `thesis-coverage-guards-amendment-2.md`: +10.9 % per walk [+9.4, +12.7]. The fill now rides on the
label's text wireframe as `bg` (agreed with REVL-47768: no new key; old viewers ignore it on text, and
masked text keeps it); a rounded or bordered label keeps a shape. The viewer draws `bg` behind text.
The coverage run, the guard round and the benchmark are re-run on this shape; the first coverage run
(primary −85.2 pp) is reported but does not decide.
