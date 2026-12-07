# Taps thesis (REVL-48946, preregistered)

Written and committed before the first measured `taps-*` run. Pilots (round 0, n = 1 per arm) shaped the harness and are not analysed.

## Question

Does `InteractionInstrumentation` record each tap as the right `app.widget.click` or `app.screen.click`, with the right widget, name, position and time, and what does it cost the main thread per tap? How does it compare with session replay's click events (`recordsTouches` on), the only tap events the fork emits today?

## Arms

All three run every instrumentation except session replay, unless stated otherwise, on HackerNewsDemo built Release from this commit.

- `taps-off` (`notaps`): no tap instrumentation. The before state.
- `taps-on` (`taps`): `InteractionInstrumentation` with `capturesWidgetName`, `capturesCoordinates` and `capturesScreenClicks` on. The after state.
- `taps-replay` (`replaytaps`): session replay on with `recordsTouches`, no `InteractionInstrumentation`. The reference to beat.

## Truth

TapLab shows 20 targets: UIKit buttons with and without identifiers, a `UISwitch`, cards with tap recognizers, table rows; SwiftUI buttons and tap gestures with and without `interactionWidget(id:name:)`, a `Toggle`, `List` rows; a blank area in each toolkit. The harness taps each target twice per run with AXe (simulated HID touches), in an order shuffled from the run's seed. Truth per tap: the tapped target and point (harness), the touch-up `dispatch` signpost interval around `UIApplication.sendEvent(_:)` (xctrace), and the `tapped` signpost the target's own action writes (xctrace). A tap is verified when its widget's action fired, or when it hit a blank area. A target whose action never fires is reported as unverified and left out of accuracy.

## Expected answer and the rule I judge `taps-on` by

n = 10 runs per arm, about 40 taps per run. Each criterion passes or fails; the change passes only if every criterion passes.

Accuracy, over verified taps in `taps-on`:

1. Detection: every verified tap yields exactly one click event, and no run has an unpaired click.
2. Event: 100 % correct event name for UIKit widgets, marked SwiftUI widgets, SwiftUI views UIKit renders (`List` rows) and blank areas. Unmarked SwiftUI `Button` and `onTapGesture` taps are expected as `app.screen.click` (no widget identity) and are reported, not judged.
3. Identity: 100 % exact `app.widget.id` for identified and marked widgets; for unidentified UIKit widgets and `List` rows, one `app.widget.id` per target across all taps and runs, and no id shared by two targets.
4. Name: at least 99 % correct `app.widget.name` for targets with a visible label, excluding unmarked SwiftUI views.
5. Coordinates: every error at most 0.5 pt (one pixel at 3x plus rounding).
6. Time: every `app.widget.click` timestamp between 50 ms before and 1 ms after the start of its touch-up dispatch, p50 between 10 ms before and 0 ms.
7. Beats replay: event and name correctness higher than `taps-replay`'s with non-overlapping 95 % Wilson intervals, and identity exactness at least replay's.

Cost, `taps-on` minus `taps-off`:

8. Touch-up dispatch: median difference at most 0.25 ms, upper bound of its 95 % bootstrap interval at most 0.5 ms.
9. Touch-down dispatch: upper bound of the 95 % bootstrap interval of the median difference at most 0.25 ms.
10. Time Profiler samples inside the instrumentation's own frames, on the main thread: at most 250 µs per tap.
11. No hang (Hangs instrument) in any `taps-on` run.

Baseline: `taps-off` emits no `app.widget.click` or `app.screen.click`.

Expected from the pilots: criteria 1 to 11 pass; replay identifies only identified UIKit widgets and names none.

## Schedule

Ten rounds, `mac/round.py --round r --seed 2000+r --only taps-on,taps-off,taps-replay --measured 1`, on one Revyl Mac (Apple M5 Pro, virtual), iPhone 18 Pro Max simulator, iOS 27.0, Xcode 27.2. Scored by `score/taps.py <runs> --out <dir> --measured 1`. A run fails if it has no `sync` signpost or no TapLab layout; failed runs are reported, not replaced.
