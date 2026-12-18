# Masked text in Replay Lab cards

Registered before the first page run on December 18, 2026. The SDK substitutes
an asterisk per non-space UTF-16 unit. Asterisks have different advances: the
same length need not give the same line count. In a feed whose card positions
depend on measured heights, reflow can move the footer into the next card. A
mask that respects the source block's line budget should reduce that error
without exporting characters, glyph widths or per-word measurements.

## Setup

Run a self-contained Replay Lab web view on one Revyl Mac's iOS simulator.
Use a fresh process and document for each launch, one launch at a time.
Default SDK privacy, no network content. Use a compact article feed with
fixed row positions, proportional type, text-only paragraphs, a colored
footer and a visible heading. Vary copy or available width by block. Include
a separate short-label/control screen, and a timed color marker for sync.
Exercise both the initial document and a changed paragraph. Collect source
and replay UTF-16 lengths, range line counts and footer intersections. The
first base-only diagnostic launch is excluded, not a scored block.

SDK `c2abe1ba` twice (A and A2), candidate B, viewer `3a19393d` on all
exports. Ten blocks, arm order shuffled in each using Python's
`random.Random(63595)` in sequence, starting with `["A","A2","B"]`.
Freeze candidate before block one. Record all attempts. Retry the same
slot for infrastructure failure or an independently missing source state;
a missing replay of a reached state fails, not a retry.

## Decision

- Primary: per-launch median mismatch over the reached feed states versus
  the original WKWebView pixels, whole web viewport, eval `30aa3ca`'s
  `pixel_diff.mismatch` at one CSS pixel. Require both A/A directions'
  95% upper bounds ≤ +0.50 pp and B−pooled A upper < 0. Also require
  reproduced overlap on base and none on B. Do not score a state whose
  source marker and geometry did not confirm it.
- Guards: other reached screen mismatch ≤ +0.50 pp; absolute offset of
  replay marker transitions versus source ≤ +100 ms; zero additional
  lost headings; median replay bytes/min ≤ 1.10×; same-Mac warmed UIKit
  captures at the default maximum four walks/s ≤ +0.5 pp main-thread
  share. Report walk time. Report, rather than gate, a guard screen or
  lag whose A/A comparison exceeds its bar in either direction. List these
  before interpreting B. Compute differences of medians with a 10,000
  draw paired block bootstrap, seed 63595, central 95% intervals.
- Run `privacy_leaks.py` from eval `30aa3ca` on real default logs and
  simulator film with nonempty OCR and no exemptions. Require zero new
  leaks, no image bytes or touches, and a planted leak detected. Check
  initial and changed text for any non-mask payload. Keep all film,
  builds and logs local, outside Git. No wire changes.

## Amendment: ancestor resizing

Registered before running the revised candidate. The first candidate
`3541a2e4` kept the right height after an unrelated style change but fixed
it in place across changes to its parent: a 44 px paragraph stayed 44 px
at both 650 px and 100 px parent width, versus 22 and 88 px at source.
Discard that candidate regardless of its feed score. Repeat all ten blocks
with two fresh independent base launches and one revised candidate each,
same ordering, inputs, metrics and bars. Do not pool rounds. Additionally,
require the 208 → 650 → 100 px width sequence to match all three original
paragraph heights, preserve the changed text color and drop the override
when the block gains another child. Verify with the original viewer.
