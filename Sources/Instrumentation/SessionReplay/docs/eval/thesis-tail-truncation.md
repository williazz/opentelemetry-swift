# Thesis: ellipsizing line-limited text the app truncated (KotlinConf speaker line)

Preregistered 2026-12-09, before batch `ktt` it governs. Nothing here changes after the first measured run. Gates follow CREW.md and the Captain's brief of 2026-12-09 22:11Z.

## Defect

REVL-49673 found that KotlinConf (Compose Multiplatform) ellipsizes a session's speaker line in a 384 pt frame. The line is on the wire in full, but replay draws it 1,061 pt wide.

The wire's `tr` absent means "the default, an ellipsis at the end" (`ReplayText.truncation`; `Wireframe.init` maps `.tail` to nil). The viewer's `fitText` truncates only when `tr` is present. Without `tr`, it shrinks the font to 0.6 and then draws the whole line at full size.

Every capture path sends the same shape for a tail-truncated single line:
- **UIKit:** a `UILabel` with the default `lineBreakMode`.
- **SwiftUI:** `Text.lineLimit(1)`.
- **Compose:** `maximumLines = layout.lineCount`, which is 1.

Each sends the whole string, no `ln` (one line), no `tr`, and the label's own frame width. `TailTruncationTests` pins this for UIKit and SwiftUI.

## Change

- **Viewer** (`dev/session-replay-viewer-tail-truncation` 7c2a14d4 on f5ba9094): a text without `tr` and with a line limit (`ln` absent or ≥ 1) that still overflows after shrinking to the 0.6 floor is drawn at its own size. It is then cut with an ellipsis at the end of its last line, as `tr` absent means.
  - Text that shrinking fits is drawn as before.
  - So is text with `ln: 0` (no line limit).
- **SDK:** unchanged. `TailTruncationTests` pins the wire contract above.
- **Wire:** unchanged. Old viewers keep spilling the line, and new viewers read old records the same way.

## Design: paired renders of the same runs

The change is in the viewer only, so both arms are the same recorded runs, rendered twice. Every guard that comes from the records (lag, title loss, bytes/min, main-thread time) is identical across arms by construction. The same-Mac capture benchmark does not apply, because no SDK code changes.

- **Runs:** `eval/ci/run_eval.py --sdk-ref dev/session-replay --apps kotlinconf --n 12 --sessions 1` from `dev/session-replay-eval-ci` 2113e822, with SDK `dev/session-replay` e6086d14. That is one build, then 12 tours one at a time (the #9122 hold). Runs that run_eval drops are listed. If fewer than 10 remain, the round is void.
- **Renders:** each run is rendered three times by `eval/motion_score.py --viewer v1`, all on one machine:
  - `tb0`: viewer core f5ba9094, the control.
  - `tb0a`: the same f5ba9094 build again, the A/A arm.
  - `tb1`: viewer core 7c2a14d4, the change.
- **Scorer:** `rescore_tail.sh` drives the renders; run_eval's own `motion-v1` files are kept aside and restored.

## Gates

Effects are the median of per-run paired differences, change minus control, with a 95 % bootstrap CI over runs (10,000 resamples, seed 49101).

1. **Primary:** the mean pixel diff over every scored sample (motion and still), with CI upper below 0.
2. **Per-screen guards:** for each screen label, the mean pixel diff over samples whose nearest recording frame has that label, with CI upper at most +0.5 pp. The labels are privacy, notifications, schedule, session, speakers, info, about_app, about_conference, kodee and settings.
3. **A/A:** `tb0a` − `tb0` on the same statistics. Any screen whose A/A CI upper exceeds +0.5 pp is reported-only in gate 2.

Reported, not gated: motion-only and still-only pixel diff, `pixel_diff_nontext`, and per-screen effects. The host-speed exclusion of earlier rounds doesn't apply, because both arms are the same runs.

**Verdict:** pass when at least 10 runs are scored, the primary passes, and every per-screen guard passes or is reported-only.

## Analysis scripts

Kept outside the repository and fixed by hash before the first run:

| Script | SHA-256 |
| --- | --- |
| `gate_tail.py` | `f6628d2d965bb0372b47606b40c0fba508fe5f9daf31480c83b4ee0103aca472` |
| `rescore_tail.sh` | `4d932562b3a7cadf1152086e0bea1f335383d7a4801f0b748a6b6b9e13b96656` |

## Result (batch `ktt`, 2026-12-09)

**The round passes.** The build was bb991f73-7836-430e-85ac-bfc3a25b9907 (traced SDK 97fba891 on e6086d14). All 12 tours scored (`kot59bb01`–`kot59bb12`), with none dropped.

| Statistic | A/A `tb0a` − `tb0` | `tb1` − `tb0` | Rule | Verdict |
|---|---|---|---|---|
| Pixel diff, all samples | 0.000 pp [0.000, 0.000] | −0.0011 pp [−0.0011, −0.0011] | upper < 0 | pass |
| Session screen | 0.000 [0.000, 0.000] | −0.0057 [−0.0058, −0.0055] | upper ≤ +0.5 | pass |
| Schedule screen | 0.000 [0.000, 0.000] | −0.0006 [−0.0007, −0.0002] | upper ≤ +0.5 | pass |
| Every other screen | 0.000 [0.000, 0.000] | 0.000 [0.000, 0.000] | upper ≤ +0.5 | pass |

Reported only: motion −0.0013 pp, still −0.0011 pp, `pixel_diff_nontext` −0.0015 pp. The renderer is deterministic, so the A/A is exactly 0 and no screen is reported-only. In `kot59bb01`, 239 of 2,664 samples moved, all of them better but one.

The effect is real but small. The only line the change touches is the session screen's speaker list, a 384 pt frame at 13 pt. Before the fix, it ran past its frame to the screen's edge (440 pt), which clipped it. After the fix, it ends in an ellipsis inside its frame, as the app draws it. No other KotlinConf text overflowed its frame.
