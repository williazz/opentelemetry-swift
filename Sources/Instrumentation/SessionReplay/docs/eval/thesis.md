# Thesis: logs-based replay against Revyl screen recordings

Written 2026-12-06 before the first measured run, and committed with the code it measures.
The eval report cites this file's commit SHA and time. Nothing here changes after the first measured run.

Three pilot runs (`probe-1` to `probe-3`) shaped the scenario and the expectations below. They are
excluded from every result.

## Question

On the HackerNewsDemo app in a Revyl iOS simulator, how faithfully does `SessionReplay`'s
wireframe replay, rebuilt from OTLP logs alone, reproduce what the Revyl screen recording of the
same run shows, per screen type, and what does each medium cost in bytes per minute, device CPU
and main-thread time?

## Expected answer

Fidelity, with text masking off, scored per sampled frame against the recording:

| Screen type | Layout recall at IoU 0.5 | Text recall | Screen identity | Why |
| --- | --- | --- | --- | --- |
| UIKit list (Hacker News home, comments) | 0.6 to 0.85 | 0.75 to 0.95 | at least 0.9 | Labels and cells are plain `UIView`s the walk reads directly. |
| SwiftUI (Settings, SwiftUI Shapes) | 0.3 to 0.7 | below 0.1 | at least 0.8 | SwiftUI draws text into bitmap layers with no string, so replay shows sized bars; shapes come through as `CALayer` colours. |
| Modal sheet | 0.5 to 0.8 | below 0.2 | at least 0.8 | Same window, SwiftUI content drawn as bars. |
| Keyboard | below 0.3 inside the keyboard | 0 inside the keyboard | at least 0.9 | The keyboard draws out of process; replay shows a placeholder of its frame. |
| Web view | below 0.2 inside the web view | 0 inside the web view | at least 0.9 | Out-of-process rendering; placeholder only. |
| Animation | 0.3 to 0.7 | 0.7 to 0.95 | at least 0.9 | Walks sample at 4 Hz at most, so a moving element lags by up to 250 ms. |
| Images | 0.6 to 0.9 | not applicable | at least 0.9 | Image frames are exact; pixels are placeholders by default. |

Normalized-wireframe SSIM tracks layout recall and stays below 0.6 for web views and images in
placeholder mode. Time lag between a screen change in the recording and the same change in replay
has a p50 between 0.1 and 0.6 s, set by the walk interval plus the transition animation. Frames
missing from replay are mostly animation intermediates; replay frames missing from the recording
are rare.

Cost:

- Replay bodies, uncompressed JSON: p50 between 20 and 150 KB per minute of active use; gzip in
  the OTLP/HTTP exporter cuts wire bytes by at least 4×. The Revyl H.264 recording of the same run
  is at least 1 MB per minute, so replay is at least 10× smaller on the wire.
- Main-thread time spent walking the view tree: p50 per walk between 1 and 8 ms on the simulator,
  and at most 2 % of main-thread time per minute, the configured budget.
- Process CPU with replay on minus off: p50 at most 3 percentage points.

## Where replay is expected to fail

Out-of-process content (keyboard, web views, share sheets), SwiftUI text that has no
accessibility element, custom drawing in `draw(_:)`, and pixel content such as photos in
placeholder mode.

## Method fixed before the runs

- App: HackerNewsDemo Release simulator build of this commit, on a Revyl iOS simulator
  (iPhone 18 Pro Max, iOS 27.0, 440×956 points).
- Scenario: `Examples/SessionReplayPlayer/drive/scenario.json` (`tour-v1`, 21 steps), unchanged
  for every run.
- Arms, interleaved in an order shuffled with a logged seed:
  - `replay`: replay on, text masking `none`, image content on. Fidelity and cost. n = 10.
  - `off`: replay off, everything else equal. CPU and wire-byte baseline. n = 10.
  - `private`: the shipping defaults, masking `all`, images `placeholder`. Bytes only. n = 6.
- Clock alignment: touch-down times in replay records anchor app time to the recording's timeline
  (`video_timestamp_start`). The recording's pixels trail that timeline by a constant pipeline
  delay, about 1 s in the pilots, estimated per run from the earliest touch-to-first-pixel-change
  lags and removed before scoring.
- Summaries: p50 and p90 with order-statistic 95 % confidence intervals on the p50; no means, and
  no ratios for latency.
