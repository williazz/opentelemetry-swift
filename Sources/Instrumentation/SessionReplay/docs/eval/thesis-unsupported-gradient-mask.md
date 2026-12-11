# Unsupported gradient masks (REV-8161)

Preregistered before round `tm1`. This is a degraded fallback, not glyph rendering.

The coverage app's `swiftui.graphics.shadow-blur-mask` screen paints a gradient through the
word “MASK”. In the retained layer tree the gradient is a child of a masked container. The
mask's content is a drawing layer with a backing store, not a shape path. Capture represents
neither that backing store nor a safe glyph mask. On SDK `26d68013` it does send the child
gradient, including an average-colour background, as a 120×80 rectangle. Removing `cp` from
the control records does not change that rectangle. The original, pre-gradient build omitted
it. Neither build reproduced the letters.

The candidate suppresses the gradient stops and their derived average fill below a mask the
walker cannot represent. It does not traverse the mask contents, read characters, trace glyphs,
capture pixels, introduce a wire field, or suppress the image or other children. Representable
rectangular and path clips follow the existing path.

## Coverage and privacy

Use only `swiftui.graphics.shadow-blur-mask` on the pinned coverage app `eb101dc2`. Compare
base `26d68013` (A) and this source change (F) at n=10 per SDK per content/private arm, interleaved
with seed 8161. Viewer `fb2ca01e`, scorer `eb101dc2`. Reuse the pinned base app build from the
inventory regrade. The three retained content runs per revision are diagnostics, not additional n.

- Primary: run-median region pixel difference on `mask#text`, content arm. F − A 95% percentile
  bootstrap upper < 0, using 10,000 independent run resamples with seed 8161.
- Restoration reference: the original, pre-gradient coverage build's retained content captures
  (`sga-01/02/05`) scored 17.62% on the primary. F must not exceed that median by more than
  0.5 pp. It is a reference for the **omission**, not a claim of accurate text rendering.
- Report and gate `mask#gradient` and the supported even-odd path region separately against A:
  CI upper ≤ +0.5 pp each. The primary must be estimable in all ten runs per arm. Report the
  remaining screen regions and check unaffected wireframes on retained pairs. Do not count
  literal suppression of a fill as matching a glyph.
- Require zero private-arm leaks, with no glyph outlines, text, image or new payload emitted for
  the masked gradient. Verify that the even-odd `cp` survives and the separately masked image
  remains subject to the existing privacy policy. No broad inventory rerun.

## Ordinary guards

Wikipedia, Swiftfin and Pocket Casts use two independent base arms and one candidate arm at ten
runs each, interleaved within app, seed 8162, one slot. Use the g16 settled typing window for
Wikipedia, g14 scenarios elsewhere, the same viewer for all arms, and the reach and minimum
three-lag-event rules. Apply the arm-blind app-server infra retry; do not retry a host-app crash.
Use the in-round A/A to flag non-estimable measures and noisy pixel/lag measures (upper above
+0.5 pp/+100 ms), and freeze their list before comparing F. Record all effects, no post-hoc
exclusions. Per-app and gated per-screen pixel CI upper ≤ +0.5 pp; gated lag p50 upper ≤ +100 ms.
Report title loss and bytes/min; require no new title loss or statistically supported increase
in bytes/min. Report cloud-sim main-thread time. Same-Mac capture benchmark uses the existing
20-alternation harness: ratio above 1.10 with CI excluding 1 fails.

If a gate fails, record it and diagnose; do not change the gate or promote from that round. No
fork-main push. An SDK merge, if qualified, requires the usual candidate CI and viewer checks.

### Guard conventions fixed before the first guard-app build

Compare F to A1; A2 − A1 is the A/A. For title loss use the earlier Wikipedia gate: a run loses
“Data & Privacy” when no replay record contains the title by the next-to-languages tap; test an
increase with one-sided Fisher exact at α = 0.10. Other apps do not have this title. A supported
bytes/min increase means the lower bound of the 95% F − A1 interval is above zero. These use the
ordinary guard tours, not the coverage app's synthetic title or the CI benchmark.

## tm1 result: not eligible for promotion

The pinned scorer produced **no aligned score in any arm**. This single-screen tour contained
only its closing tap; the scorer requires two matching touch/action pairs to align the recording.
One base and one candidate content arm each completed 10 runs, while private runs completed
10 for the base and 9 for the candidate. Neither the missing alignment nor the missing private
run is waived. The ordinary app guards were not started.

As a diagnostic only, aligning on the sole touch in each recording gave `mask#text` 82.42% on
A and 17.62% on F (−64.80 pp, 95% bootstrap CI [−64.80, −64.80]); 17.62% is the original
omission reference. The image/gradient region changed by −0.14 pp [−0.28, +0.14]; the even-odd
path region changed by 0.00 pp [0.00, 0.00]. A single anchor cannot independently validate its
own offset; these numbers do not pass the preregistered gate.

Wire records provide separate evidence. The masked region contained the gradient shape and
derived background in all 20 completed A runs and neither shape, glyphs, text nor image in all
19 completed F runs. The separately masked image retained its content/private policy. The
even-odd path retained its origin, path data and fill rule across arms. No private leak was
observed in the completed private runs. There was no unmasked gradient on this screen, so it
does not provide a control for ordinary gradients.

Thirteen of 32 F start attempts and none of 20 A starts ended before recording a scenario step.
The failed session histories had no start time, steps or report; no replay arrived. They do not
identify install, launch or an independent infrastructure cause. The F-only skew remains
unexplained. The iOS tests passed (48763110442). The separate same-Mac capture benchmark passed
(48763216652): median walk-time ratio 1.003 [0.996, 1.013], 20 alternations per arm.
