# Thesis: drawn bitmaps in replay (REV-7480, fix 3 of 5)

Written before the measured runs.

## Defect and cause

The REVL-49686 coverage audit confirmed at n = 10 that content an app view draws in `draw(_:)` replays
as nothing (ranks 1, 4 and 9: `UIView.draw`, its text, and `UIBezierPath` drawn there), and so does a
`CALayer` whose `contents` is a `CGImage` (rank 19). `UIKitCaptureSource.drawContent` handles only
labels, text inputs, image views, effect views, switches, text layers and SwiftUI drawing layers; a
backing store or a bare `contents` image has no wireframe.

## Change

- **SDK** (`dev/session-replay-fix-bitmaps`, stacked on fix 2): two triggers become `.image`
  wireframes labelled `lb: "drawn"`: an app view class that overrides `draw(_:)` (checked once per
  class, app bundle only), and a plain or app `CALayer` whose `contents` is a `CGImage` with no
  `UIView` delegate. Name agreed with REVL-47768.
- **Privacy**: a drawn bitmap is an image. It is rendered (a temporary layer's `render(in:)`) only
  when `images: .content` and no mask or hide override applies; otherwise the wireframe goes as a
  placeholder, as image views do today. Under the default configuration no drawn pixels leave the
  device.
- **Cost cap**: at most 8 renders per capture walk; each render is cached per layer against its
  contents identity and size, so an unchanged drawing is not rendered again.
- **Viewer**: unchanged; it draws `.image` wireframes already.

## Arms and runs

- **Coverage app**: `base` = the coverage app on `dev/session-replay` after fix 2 merges, scored with
  that head's viewer; `new` = the same plus this change, scored with the same viewer. Tour `cb3`:
  uikit.graphics.custom-drawing, uikit.graphics.layer, uikit.graphics.shape, uikit.graphics.gradient,
  uikit.images.contentmode, uikit.text.label, swiftui.graphics.shapes, swiftui.navigation.toolbar.
  10 runs per arm, interleaved, content arm (text and images captured), iPhone 18 Pro Max,
  iOS 27.0. Plus 3 `new` runs on the private arm (default privacy) for the leak check.
- **Guard apps**: Wikipedia, Swiftfin and Pocket Casts, each built on the fix-2 head (`base`) and
  this change (`new`), 10 runs per arm, interleaved, scored with the same viewer.

## Metrics

From `score_coverage.py` and `eval/coverage/compare_fix.py` (coverage app), `score_run.py` and
`motion_score.py` (apps).

- **Primary**: per run, the median region pixel diff over the rows whose component draws its own
  bitmap: `UIView.draw`, `CALayer.contents`, `UIGraphicsImageRenderer`, `UIBezierPath`.
- **Guard, coverage app**: per run, the median region pixel diff over every other row in the tour.
- **Guards, apps**: per run, session median pixel diff; `score_run.py` lag p50; main-thread ms per
  minute and replay bytes per minute from the cost block.
- **Leak check**: private-arm region rows with an image wireframe carrying content (`images`
  column), and replay records with an `lb: "drawn"` wireframe carrying an image id.

## Decision rule

Effects are differences of per-arm medians (new minus base) with 95 % bootstrap CIs (10,000
resamples). Merge if all hold:

1. Primary: CI upper bound below 0.
2. Coverage guard: CI upper bound ≤ +0.5 pp.
3. Each app's session pixel diff: CI upper bound ≤ +0.5 pp.
4. Each app's lag p50: CI upper bound ≤ +100 ms.
5. Each app's main-thread ms per minute: CI upper bound ≤ +10 % of the base median, or +5 ms/min,
   whichever is larger.
6. Leak check: 0 rows and 0 records.
7. Coverage app replay bytes per minute: reported, and the content-arm increase stated; the guard
   apps run default privacy, so their bytes per minute must stay within the main-thread rule's
   noise (CI upper bound ≤ +10 % of the base median).

## Predictions

The primary falls by more than 20 pp: the custom-drawing and layer regions go from empty to drawn.
Text drawn in `draw(_:)` appears as pixels, not as a text wireframe, so OCR recall rises there but the
replay still cannot mask that text separately; masking follows the image rule. Content-arm bytes per
minute rise on the coverage tour; the guard apps' bytes and main-thread cost do not move, since they
render nothing under default privacy.

## Logs-only revision (Captain ruling, 2026-12-08 21:08Z)

Replay is logs-only: the SDK never rasterises the app's UI, on any privacy setting. A view that paints
itself in `draw(_:)` is sent as the `lb: "drawn"` placeholder with the view's `backgroundColor` as `bg`;
nothing is rendered. A `CGImage` the app sets on a layer's `contents` is an app-supplied image, like
`UIImageView.image`: it is sent as it is (no render) under `images: .content` and the mask and hide
overrides, and as a placeholder otherwise. The per-walk render cap and budget check of amendment 5 go
with the render path. This is a compliance change, not a gated fix; the coverage re-check at n = 10
reports how much of the −34.3 pp primary survives.
