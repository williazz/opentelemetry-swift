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
