# Thesis: the SwiftUI read budget per walk (REV-7472 b and e)

Written before the measured runs.

On Wikipedia's Data & Privacy page, the replay shows no page text from 5.5 to 6.9 s (b) and keeps page 1's blue
Next tint over the same window (e). Both are read cost: the page's first display-list read spans 7 walks at the
6 ms per-walk SwiftUI budget. This probe measures what raising the budget to 8, 10 or 12 ms buys and costs.
It's a table for Billy's tradeoff, not a pass/fail rule.

## Build and arms

`dev/session-replay-budget-probe` (12f4ee8e): `dev/session-replay` with the data-privacy and infinite-frames
fixes, the scheduler trace, `SESSION_REPLAY_SWIFTUI_BUDGET_MS` (probe only) and a `CADisplayLink` counter of
missed frames in each trace record. Arms `b6`, `b8`, `b10` and `b12` launch the same build with the budget set.
Wikipedia: 12 runs of `b6` and 6 each of the others. NetNewsWire: 4 runs per arm.

## Metrics, per run

- **Walk p95:** the 95th percentile of the trace's main-thread milliseconds per walk.
- **Dropped frames per minute:** the display link's missed frames over the run, per minute of trace.
- **b (Wikipedia):** from the first touch on the page-1 Next button to the first record whose state holds
  the text "Data & Privacy".
- **e (Wikipedia):** from the same touch to the first record whose state has no `6699ff` shape at the
  Next button's frame.

Each arm reports medians with 95 % bootstrap CIs, and the change from `b6`. The share of (b) or (e)
removed is `(b6 − arm) / (b6 − floor)`, where the floor is the app's own time from that touch to the Data &
Privacy title, read from the recordings.
