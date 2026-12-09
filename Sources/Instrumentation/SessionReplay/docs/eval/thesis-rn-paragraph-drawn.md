# Thesis: React Native paragraph text under drawn placeholders (REV-7480)

Written and committed before any run it governs.

## Defect and cause

Since 96072e22 (logs-only drawn views), a view that overrides `draw(_:)` is sent as a `drawn` placeholder.
React Native's Fabric paragraph, `RCTParagraphComponentView`, is read as text through its `attributedText`,
but it draws that text in a subview, `RCTParagraphTextView`
([RCTParagraphComponentView.mm](https://github.com/facebook/react-native/blob/v0.86.0/packages/react-native/React/Fabric/Mounting/ComponentViews/Text/RCTParagraphComponentView.mm#L27-L63):
"ParagraphTextView is an auxiliary view we set as contentView so the drawing..."). The walk reaches that
subview after its parent's text and sends it as a placeholder over the text. Before 96072e22 the same view
sent its bitmap, which looked like the text. REVL-49684 saw Pixy's `year_report` title "Year in Pixels" and the
month letters, all plain `<Text>`, replay as crossed `drawn` placeholders.

## Change

A view whose superview is a Fabric paragraph whose text the SDK reads is not sent as `drawn`: the parent
already sent its text. A paragraph whose text can't be read keeps the placeholder. No wire change.

## Arms and runs

- `base` = Pixy (`dev/session-replay-eval-pixy` 324b13db, `apply.sh`) on SDK `dev/session-replay` f386f53c,
  which contains 96072e22; `new` = the same on this commit's parent, f386f53c + the fix.
- 5 runs per arm (the Captain's n for this fidelity fix), interleaved, scenario `pixy-v1`, seed 51733,
  fresh run names `rnp*`, one Revyl session or build at a time. Viewer bundle v1cp.

## Metrics and decision

From `score_run.py` with `screens-pixy.json`, scorer eb101dc2; effects are new − base differences of
per-arm medians with 95 % bootstrap CIs (10,000 resamples).

- **Primary:** Pixy text recall, run median. Merge needs its CI lower bound above 0.
- **Guards:** Pixy app median per-screen pixel diff CI upper ≤ +0.5 pp; lag p50 CI upper ≤ +100 ms.
  Per-screen pixel diff is reported only: there is no A/A for Pixy at this n.
- Capture cost is not benchmarked: the check runs only for views already on the drawn path and reads
  one superview.
- Reported: `year_report` text recall, count of `drawn` wireframes per run, bytes per minute.

## Prediction

Recall rises on every screen with Fabric text, most on `year_report`; `drawn` wireframes fall to near 0;
pixel diff falls where placeholders covered text.

## Result (post-merge, round `rnpb`)

Merged as a fix-forward before this check (Captain's ruling, 08:46Z); 1b4acc4c on `dev/session-replay`.
Builds: base 91b2f17b (f386f53c), new c1ceb34c (1b4acc4c). 5 runs per arm, 0 exclusions; the first pass
`rnp01–10` was void (the receiver's URL had expired, every run `no_replay`).

| Metric | Effect [95 % CI] |
|---|---|
| Text recall, run median (primary) | −0.057 [−0.098, +0.034]: fails, CI spans 0 |
| App median per-screen pixel diff | −0.32 pp [−0.69, −0.07] |
| Lag p50 | −144.5 ms [−216, +4] |
| `drawn` wireframes per run | 2,084 → 781 |
| Bytes per minute | −85,387 [−129,314, −29,126] |

The primary was the wrong metric for this change. Replay text tokens are the viewer's drawn lines with
\`vf ≥ 0.5\`, and \`vf\` (\`eval/wireframes.js\`) counts only clip and viewport, not wireframes painted over
the line, so text under a \`drawn\` placeholder already counted as recalled in the base (0.875). The
change cannot move recall; the measured effect spans 0. Pixel diff, which sees the placeholders, falls.
Per-screen \`timeline\` rose +2.55 pp [+2.54, +2.55] (reported only, no A/A).
