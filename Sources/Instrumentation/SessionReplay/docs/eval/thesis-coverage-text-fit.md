# Thesis: text fitting in replay (REV-7480, fix 4 of 5)

Written before the measured runs.

## Defect and cause

The REVL-49686 coverage audit confirmed at n = 10 that text set to shrink (`minimumScaleFactor`,
rank 8; `adjustsFontSizeToFitWidth`) replays at its declared size and wraps or overflows, and that
truncated text (`truncationMode`, `lineBreakMode`) replays wrapped instead of ellipsized. The text
wireframe carries the declared font size and line count but neither the scale factor nor the
truncation mode, and the viewer wraps on its own.

## Change

- **SDK** (`dev/session-replay-fix-text-fit`, stacked on fix 3): two additive text fields, `t.ms`
  (minimum scale factor, sent only when below 1) and `t.tr` (truncation: `h` head, `m` middle,
  `c` clip; tail, the default, is omitted). `UILabel` sends `ms` when
  `adjustsFontSizeToFitWidth` is on and `tr` from `lineBreakMode`. A SwiftUI text run gets `ms`
  when its frame is shorter than 0.95 of its line height (the run was shrunk), and `tr` from its
  paragraph style. Names agreed with REVL-47768.
- **Viewer** (`dev/session-replay-viewer-text-fit-ms`): `fitText` shrinks down to `ms` before it
  wraps, and ellipsizes at the head, middle or tail only when `ms` or `tr` is present, so a record
  with neither renders byte-identically to today.

## Arms and runs

- **Coverage app**: `base` = the coverage app on `dev/session-replay` after fix 3 merges, scored with
  that head's viewer; `new` = the same plus this change, scored with the text-fit viewer. Tour
  `ct4`: uikit.text.label-layout, swiftui.text.layout, swiftui.text.decoration, uikit.text.label,
  swiftui.text.fonts, uikit.images.color, swiftui.navigation.toolbar, uikit.collections.stackview.
  10 runs per arm, interleaved, content arm, iPhone 18 Pro Max, iOS 27.0.
- **Guard apps**: Wikipedia, Swiftfin and Pocket Casts, each built on the fix-3 head (`base`) and
  this change (`new`), 10 runs per arm, interleaved, scored with each arm's viewer.

## Metrics

From `score_coverage.py` (with `--ocr`) and `eval/coverage/compare_fix.py` (coverage app),
`score_run.py` and `motion_score.py` (apps).

- **Primary**: per run, the median region pixel diff over the rows whose component fits text:
  `minimumScaleFactor`, `truncationMode`, `lineLimit`, `allowsTightening`,
  `UILabel.adjustsFontSizeToFitWidth`, `UILabel.lineBreakMode`, `UILabel.numberOfLines`.
- **Secondary, reported**: the same rows' OCR text recall.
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

Bytes per minute are reported, not gated: the change adds at most two short keys per shrunk or
truncated text.

## Predictions

The primary falls, by less than the drawing fixes: the regions already hold the right text, and the
change moves its size and line breaks. `UILabel.adjustsFontSizeToFitWidth` and the truncation modes
move most. SwiftUI `minimumScaleFactor` moves only if a shrunk run's frame is shorter than its line
height, which is unverified; if it is not, those rows stay as they are. Masked text keeps its masked
length, so the private arm is unchanged.
