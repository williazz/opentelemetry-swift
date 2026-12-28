# Thesis addendum: SwiftUI text from display lists

Written 2026-12-06 before the first measured run of the SwiftUI text change, and committed with
the code it measures. It adds to [thesis.md](thesis.md), which stays unchanged. Nothing here
changes after the first measured run.

Pilot runs `probe-4` to `probe-9` shaped the reader and the expectations below. They are
excluded from every result.

## Question

With SwiftUI text read from each hosting view's last display list, how much of the SwiftUI text
the Revyl recording shows does replay reproduce, does replay now name the same screen as the
recording on the SwiftUI screens, and what does it cost against the first eval?

## Baseline

The first eval (runs `m01` to `m26r`, build of [`dba3bdcf`](https://github.com/williazz/opentelemetry-swift/commit/dba3bdcfe0cfaa217e84f5da3dcf7862f1636354)):

| Screen | Text recall p50 | Screen agreement |
| --- | --- | --- |
| Settings | 0.02 | 0 |
| Modal sheet | 0.20 | 0 |
| SwiftUI Shapes | 0.50 | 0 |

Cost: 1.31 ms of main thread per walk and 214.8 ms per minute; 70.8 KB per minute on the wire
with masking off and 34.0 with the shipping defaults; app CPU 2.3 % with replay on, 1.5 % off.

## Expected answer

| Screen | Text recall p50 | Screen agreement | Why |
| --- | --- | --- | --- |
| Settings | 0.6 to 0.9 | at least 0.8 | Every row's `Text` is a display-list text item with its string and frame. |
| Modal sheet | 0.5 to 0.85 | at least 0.8 | The sheet's text is rasterized under a vibrancy filter; its glyph names come from the RenderBox drawing's debug description. |
| SwiftUI Shapes | 0.7 to 0.95 | at least 0.8 | Plain `Text` and a button label, as on Settings. |

Text recall on the UIKit screens does not change.

Cost:

- Main thread per walk: p50 rises by 0.3 to 1.0 ms. Most of the rise is the first reflection of
  each SwiftUI type, paid once per process; the per-minute time stays under the 2 % budget.
- Wire bytes per minute: p50 rises by at most 30 % in both the masked and unmasked arms, since a
  run's string replaces a bar of the same frame.
- App CPU, replay on minus off: p50 at most 3 percentage points, as before.

## Method

Unchanged from [thesis.md](thesis.md): same app, simulator, scenario `tour-v1`, scorer, and
summaries. New runs use the prefix `s`, a new logged seed, and the arms `replay` (n = 10),
`off` (n = 10) and `private` (n = 6), built from this commit.
