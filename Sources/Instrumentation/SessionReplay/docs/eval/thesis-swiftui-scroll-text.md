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
