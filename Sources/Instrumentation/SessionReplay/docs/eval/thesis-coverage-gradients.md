# Thesis: gradients in replay (REV-7480, fix 1 of 5)

Written before the measured runs.

## Defect and cause

The REVL-49686 coverage audit confirmed at n = 10 that `CAGradientLayer` and SwiftUI gradients replay as
nothing (ranks 10 and 20, 10/10 runs each), and that tiles filled with `Color.gradient` lose their fill
(ranks 15–18). `UIKitCaptureSource.drawShape` reads only `backgroundColor`, `borderColor` and a shape
layer's `fillColor`; a gradient layer sets none of them.

## Change

- **SDK** (3851e0fd on `dev/session-replay-fix-gradients`, base 750fb13b): a `CAGradientLayer` (and any
  subclass, such as SwiftUI's) becomes a shape wireframe with an additive `gr` field: kind
  (`a`/`r`/`c`), up to 16 colours, locations, and start and end points in unit coordinates. Names
  agreed with REVL-47768. When the layer has no visible background and every stop is opaque, `bg` is
  the stops' mean colour, so old viewers draw a flat fill; a translucent gradient sends no `bg`.
- **Viewer** (113008f6 on `dev/session-replay-viewer-gradients`, base 2f430817): draws `gr` as a canvas
  linear, radial or conic gradient clipped to the shape's rounded rect, over `bg` unless the gradient
  is opaque.

## Arms and runs

- **Coverage app**: `base` = coverage app on 750fb13b (branch `dev/session-replay-coverage-base`), scored
  with viewer v1base (2f430817); `new` = the same plus the SDK change (`dev/session-replay-coverage-fix1`),
  scored with viewer v1gr (113008f6). Tour `cg1`: uikit.graphics.gradient, swiftui.graphics.gradients,
  swiftui.graphics.gradient-usage, swiftui.graphics.transforms, swiftui.animation.transitions,
  swiftui.navigation.toolbar, swiftui.styles.glass, uikit.graphics.layer. 10 runs per arm, interleaved,
  seed 52686, content arm (text and images captured), iPhone 18 Pro Max, iOS 27.0.
- **Guard apps**: Wikipedia, Swiftfin and Pocket Casts, each built on 750fb13b (`base`) and 3851e0fd
  (`new`), 10 runs per arm, interleaved, seed 51686, scored with each arm's viewer.

## Metrics

From `score_coverage.py` and `eval/coverage/compare_fix.py` (coverage app), `score_run.py` and
`motion_score.py` (apps).

- **Primary**: per run, the median region pixel diff over the rows whose component is a gradient:
  `CAGradientLayer`, `Gradient`, `AnyGradient`, `LinearGradient`, `RadialGradient`, `AngularGradient`,
  `EllipticalGradient`, `MeshGradient`.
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

Bytes per minute are reported, not gated: a gradient adds at most 16 short colours per layer.

## Predictions

The primary falls by more than 20 pp: the uikit and SwiftUI gradient regions go from empty to drawn.
`MeshGradient` stays wrong (it is not a `CAGradientLayer`). The guards move within noise; Swiftfin's
session pixel diff may fall, since its hero backdrop is a gradient.
