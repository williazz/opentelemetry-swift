# Thesis: paths in replay (REV-7480, fix 2 of 5)

Written before the measured runs.

## Defect and cause

The REVL-49686 coverage audit confirmed at n = 10 that stroked SwiftUI shapes (`stroke`, rank 2;
`strokeBorder`; `trim`) and `CAShapeLayer` and `UIBezierPath` drawings (ranks 6 and 11) replay as
nothing or as a filled bounding box. `UIKitCaptureSource.drawShape` turns a filled `CAShapeLayer` into
its bounding rect and ignores `strokeColor`, `lineWidth` and the path itself.

## Change

- **SDK** (`dev/session-replay-fix-paths`, stacked on fix 1): a `CAShapeLayer` (and any subclass) with
  a path becomes a shape wireframe with an additive `pa` field: `d` (SVG `M`/`L`/`Q`/`C`/`Z` in the
  wireframe's coordinates, rounded to 0.5 pt, at most 256 elements), fill and stroke colours, line
  width, dash pattern and even-odd fill. `bg` stays the fill colour wherever today's recorder sends
  one, so old viewers draw what they draw today. Names agreed with REVL-47768.
- **Privacy**: `pa.d` follows the image rule. It is cleared unless images are captured
  (`images: .content`), and always under a mask or hide override or a text-input scope; colours and
  the frame stay. Under the default configuration no path data leaves the device.
- **Viewer** (`dev/session-replay-viewer-paths`, stacked on the viewer gradient change): traces `pa.d`
  and fills, strokes and dashes it; when `d` is present the `bg` rect is not drawn.

## Arms and runs

- **Coverage app**: `base` = the coverage app on `dev/session-replay` after fix 1 merges, scored with
  that head's viewer; `new` = the same plus this change, scored with the paths viewer. Tour `cp2`:
  swiftui.graphics.shape-strokes, swiftui.graphics.shapes, uikit.graphics.shape,
  uikit.graphics.custom-drawing, uikit.graphics.gradient, uikit.graphics.layer, uikit.text.label,
  swiftui.navigation.toolbar. 10 runs per arm, interleaved, content arm (text and images captured),
  iPhone 18 Pro Max, iOS 27.0. Plus 3 `new` runs on the private arm (default privacy) for the leak
  check.
- **Guard apps**: Wikipedia, Swiftfin and Pocket Casts, each built on the fix-1 head (`base`) and this
  change (`new`), 10 runs per arm, interleaved, scored with each arm's viewer.

## Metrics

From `score_coverage.py` and `eval/coverage/compare_fix.py` (coverage app), `score_run.py` and
`motion_score.py` (apps).

- **Primary**: per run, the median region pixel diff over the rows whose component draws a path:
  `CAShapeLayer`, `UIBezierPath`, `stroke`, `strokeBorder`, `trim`, `Path`, `Shape`, `Circle`,
  `Capsule`, `Ellipse`, `RoundedRectangle`, `UnevenRoundedRectangle`.
- **Guard, coverage app**: per run, the median region pixel diff over every other row in the tour.
- **Guards, apps**: per run, session median pixel diff; `score_run.py` lag p50; main-thread ms per
  minute and replay bytes per minute from the cost block.
- **Leak check**: the number of replay records in the private-arm runs whose wireframes carry `pa.d`.

## Decision rule

Effects are differences of per-arm medians (new minus base) with 95 % bootstrap CIs (10,000
resamples). Merge if all hold:

1. Primary: CI upper bound below 0.
2. Coverage guard: CI upper bound ≤ +0.5 pp.
3. Each app's session pixel diff: CI upper bound ≤ +0.5 pp.
4. Each app's lag p50: CI upper bound ≤ +100 ms.
5. Each app's main-thread ms per minute: CI upper bound ≤ +10 % of the base median, or +5 ms/min,
   whichever is larger.
6. Leak check: 0 records.

Bytes per minute are reported, not gated: a path is at most 256 elements, but the guard apps use the
default privacy, so they send none.

## Predictions

The primary falls: `CAShapeLayer` and `UIBezierPath` regions go from empty or boxed to drawn. Whether
SwiftUI `stroke`, `strokeBorder` and `trim` move depends on SwiftUI rendering them through a
`CAShapeLayer` subclass, which is unverified; if they don't, the primary still falls but by less than
10 pp, and those rows stay as they are. Filled `Circle`, `Capsule` and `RoundedRectangle` already grade
A and should not move. The guards move within noise: the guard apps run default privacy, so they get
no path data, only the unchanged `bg`.
