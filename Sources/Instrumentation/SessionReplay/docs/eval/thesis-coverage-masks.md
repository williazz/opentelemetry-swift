# Thesis: masks and clipping in replay (REV-7480, follow-up fix 2 of 2)

Written before the measured runs. The pilot `pk1` (one run per arm, against `dev/session-replay`
96072e22) shaped the change and is reported only: CALayer.mask 0.592 → 0.027, clipShape 0.377 → 0.098,
`mask` 0.834 → 0.834, no other component moved by more than 0.01.

## Defect and cause

On 5e33d286, `mask` scored 0.834, CALayer.mask 0.592 and clipShape 0.377: replay drew masked content
unmasked. A UIKit `layer.mask` is a `CAShapeLayer` with a path; SwiftUI's `clipShape` with a
non-rectangular shape is a `SwiftUI.MaskLayer`, a `CAShapeLayer` subclass, including the even-odd rule;
`UIView.mask` is a plain layer, often rounded. The SDK sent clips only as rectangles (`cl`).

## Change

- **Wire**: `cp: {o: [x, y], d, eo?: 1}` on any wireframe, agreed with REVL-47768: the path that clips it,
  in the grammar of `pa.d`, in points from `o`, a point on the screen. Additive: old viewers ignore it
  and draw the subtree unclipped, as today; an update clears it with `cp: null`.
- **SDK** (`dev/session-replay-fix-masks`, on fix 1): a layer whose `mask` is a shape layer, or a
  rounded opaque layer, clips itself and its sublayers to that path; a plain opaque rectangle folds into
  the `cl` rectangle. Only the innermost path is sent, so a path mask inside another path mask can draw
  outside the outer one; rectangles still intersect. A path past `ReplayPath.maximumElements` sends no
  clip rather than a shortened one. A wireframe with a clip path never counts as covering what is under
  it. Text and gradient masks (SwiftUI `.mask { Text }`, alpha masks) are not paths and stay unclipped.
- **Viewer** (`dev/session-replay-viewer-clip-path` 85b4a745): applies `cp` after `cl`, with the
  even-odd rule when `eo` is set, and skips a clip path it can't trace. `cp` steps rather than tweens
  when a tween or a declared animation moves the frame.

## Arms and runs

- `base` = the coverage app on fix 1 (`dev/session-replay-coverage-mat`); `new` = the same plus this
  change (`dev/session-replay-coverage-matmsk`). Builds: `base` 5c606dea (fix 1 at adbec326),
  `new` 87ecc2d7 (fix 2 merged with fix 1 at 8bbf2502; the commit adding this file changes no source).
  Both scored with viewer bundle v1cp.
- Tour `cm2`, 12 screens: uikit.graphics.layer, swiftui.graphics.shadow-blur-mask,
  swiftui.collections.layering, uikit.images.contentmode, uikit.graphics.view, uikit.graphics.shape,
  swiftui.graphics.shapes, swiftui.graphics.composite-redaction, swiftui.graphics.transforms,
  swiftui.controls.button-shape, uikit.graphics.corner-configuration, uikit.images.imageview.
- 10 runs per arm, interleaved, content arm, seed 51731, at most 2 concurrent Revyl sessions.
- Guard apps: amendment 7.

## Metrics

From `score_coverage.py` and `eval/coverage/compare_fix.py` at scorer eb101dc2.

- **Primary**: per run, the median region pixel diff over rows whose component is CALayer.mask,
  clipShape or mask.
- **Guard, coverage app**: per run, the median region pixel diff over every other row in the tour.

## Decision rule

As fix 1: primary CI upper bound below 0; coverage guard CI upper bound ≤ +0.5 pp; guard apps and the
capture benchmark pass under amendment 7. Bytes per minute are reported, not gated.

## Predictions

The primary falls: the circle and even-odd clips match, and `mask` (text, gradient) does not move. Other
screens have no shape masks and stay within noise.
