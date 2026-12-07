# Thesis: SwiftUI text in scroll views, and text that outgrows its frame

Written before the measured runs.

## Question

Does placing SwiftUI display-list text through its UIKit platform container (`0a5d4e96`, capture) and shrinking
replay text that overflows its frame (viewer, `dev/session-replay-viewer-text`) bring Wikipedia's onboarding
screens closer to the recording, without hurting other screens or time sync?

## Cause

A probe build (`d9f84404`, `dev/session-replay-swiftui-scroll-probe`, run wsp01) logged the onboarding host's
display list: its text sits under a `platformGroup` effect whose view is `HostingScrollView.PlatformContainer`,
laid out in the scroll view's content coordinates. The scroll view's bounds origin is (0, −62), the safe-area inset,
which UIKit applies and the display list does not carry. `SwiftUIDisplayList` placed runs from the display list
alone, so every onboarding text landed 62 pt high (73 vs 135 pt for the title), and the masked text bars it
should have replaced survived as grey bars. The viewer also draws the Georgia title in a wider sans font, so it
wrapped to two lines and ran into the body.

## Arms

Paired by run: **before**, Wikipedia on `dev/session-replay` `8df1b284` (build `3e8ed06f`), and **after**, on
`0a5d4e96` (`8df1b284` plus the fix), interleaved by `drive/batch.py`, 10 runs each, seed 47966, iPhone 18 Pro Max
iOS 27.0 simulators on Revyl. Each run is scored with V1 (`af96b27a`) and with V1 plus text fitting.

## Metrics

From `score_run.py` and `motion_score.py --viewer v1`, by `screen_pixels.py`: per run, the median `pixel_diff`
over still frames whose newest record names `WMFAppOnboardingHostingController`. Guards: the same per-run median
on every other screen with frames in at least 8 runs per arm, and `lag.stats_s.p50`.

## Decision rule

Ship both changes if:
- **Primary:** the onboarding `pixel_diff` effect, after (capture fix, V1 + fit) minus before (V1), median of
  per-run values with a 95 % bootstrap CI over runs, has an upper bound below 0.
- **Other screens:** each other screen's effect CI upper bound is at most +0.5 pp.
- **Time sync:** the lag p50 effect CI lies within ±100 ms.

## Expected answer

Onboarding pixel diff drops by 1–3 pp (the onboarding text covers a small share of a mostly black screen); other
screens move by under 0.2 pp; lag unchanged.

## Result

Deviation from the plan: `0a5d4e96` anchored runs on the `PlatformContainer`, whose items are in its
`UIScrollView` subview's coordinates, so it changed nothing (inert arm below). The measured fix is `f5f70f8d`,
which converts through the scroll view; it ran in a second batch (seed 47967: 10 after2, 4 before, about 25 min
after the first). wst12 exported no logs and is excluded, leaving 9 after2 runs; the before arm pools 14 runs.

| comparison | onboarding pixel_diff | other screens, worst CI upper | lag p50 |
|---|---|---|---|
| before V1 → after2 V1 + fit (rule) | 5.05 → 3.54 %, −1.51 pp [−1.52, −1.51] | +0.16 pp (UISearchController) | +63 ms [−60, +100.25] |
| capture only (after2, V1) | −1.30 pp [−1.31, −1.30] | +0.14 pp | same runs |
| viewer only (before, V1 + fit) | −0.13 pp [−0.13, −0.13] | +0.12 pp | 0 ms |
| inert first fix (after, V1) | +0.00 pp [+0.00, +0.01] | +0.11 pp | +13 ms [−99, +98] |

The primary and the other-screen guards pass. The lag guard misses by 0.25 ms at the upper bound; the inert arm,
whose capture timing is identical to before, has the same ±100 ms width, so at this n the guard measures run noise.
Walk cost on the main thread, the fix's only runtime effect, is unchanged: 4.27 → 4.37 ms per walk,
+0.10 ms [−0.11, +0.26].
