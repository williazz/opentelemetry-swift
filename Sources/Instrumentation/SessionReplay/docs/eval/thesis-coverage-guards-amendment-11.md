# Amendment 11: fix 2's confirmatory round g16 (REV-7480)

Written and committed before any g16 run. Fix 2 failed g15 (amendment 10) on two gated measures:
Wikipedia `results+keyboard` (+0.610 upper) and Swiftfin lag p50 (+107.5 ms upper). Every other gate
passed. The Captain ruled no merge and no rereading of g15. g16 is one confirmatory round on those two
measures. **If either fails, fix 2 is parked with its data, and there is no g17.**

g16 runs only after the Wikipedia crash check (\`wkcrash\`: no-SDK against SDK 05cbc0e4, 10 runs each). If that
check finds the SDK causes the Languages→Topics crash, g16 does not run until that is fixed.

## Arms

| Arm | SDK | Builds (Wikipedia, Swiftfin) |
|---|---|---|
| A8 | 05cbc0e4 (base) | ed15c8e4, 00e5c716 |
| A9 | 05cbc0e4 (base) | the same builds, separate runs |
| F2 | cd2abd54, fix 2 | b96b3c32, 2d69307e (the g15 builds) |

15 runs per arm per app, the three arms interleaved within each app, seed 51741, fresh run names
\`g16*\`. Viewer v1cp, scorer eb101dc2 with sc1's player patch, \`guard_compare.g14.py\` with the reach rule.
One Revyl session or build at a time.

## Wikipedia scenario: deterministic typing

From g16 on, \`scenario-wikipedia.json\`'s \`type query\` step becomes a tap on the search field followed by
one \`revyl device type\` call per character of "Ada Lovelace", with 250 ms after each call returns,
then a 3 s settle. Only frames from 1 s after the last keystroke returns until the next step's tap count
toward \`results+keyboard\`. Every arm uses this scenario. Swiftfin keeps its g14 scenario.

## Infra retries

The standing rules from amendment 10 apply: app-server failures are re-run in their arm, and a run with
fewer than 3 lag events gives no lag value. A Wikipedia crash to the home screen is detected by script,
blind to arm. If \`wkcrash\` shows the crash also occurs without the SDK, such a run is re-run in its arm as
an infra retry, at most three attempts. Crashes are counted per arm either way.

## Measures and gates

Two measures, F2 − A8, each with a 95 % bootstrap CI over 10,000 resamples:

- Wikipedia \`results+keyboard\` per-screen pixel diff: upper ≤ +0.5 pp.
- Swiftfin lag p50: upper ≤ +100 ms.

A9 − A8 is the in-round A/A. By CREW.md, a measure whose A/A upper exceeds its bar is reported only. Fix 2
merges only if both measures are gated and both pass. If a measure's A/A exceeds its bar, that measure
cannot confirm, and fix 2 is parked. Everything else (other screens, app medians, bytes, main thread) is
reported only.

## Decision

Both measures pass: fix 2 merges by CREW.md onto \`dev/session-replay\`, and the viewer's \`cp\` support onto
\`dev/session-replay-viewer\`. Otherwise fix 2 is parked with g14, g15 and g16 recorded here, and no
further round is run.

## In-round A/A before the F2 comparison

Both measures remain gated. Across 15 A9 and 15 A8 runs, Wikipedia `results+keyboard` differed by
−0.130 pp [−0.24, +0.14], and Swiftfin lag p50 by −24.5 ms [−81.0, +49.5]. The upper bounds were below
+0.5 pp and +100 ms, respectively. All 30 Wikipedia base runs reached the keyboard screen in the
settled typing window. No base lag value was missing.

The worker failed once on g16wk18 (A8); the run was retried in its arm. Wikipedia crash counts are
A8 0, A9 0, F2 1 (g16wk24). The crash is counted, not retried. There is no extra crash exclusion:
the preregistered reach and scoring rules determine whether the run contributes a screen value.

## Result

Both measures passed with 15 contributing runs in each arm. The settled Wikipedia keyboard screen
changed by −0.120 pp [−0.250, +0.200] (790 A8 and 766 F2 motion samples); Swiftfin lag p50
changed by −21.0 ms [−56.5, +24.5] (7–12 transition events per run). These are guard results, not
claims of improvement. The masks coverage primary was −27.48 pp in cm2.

g16wk24 contributed seven reach frames and 53 motion samples in the typing window. The app exited
later, after the back tap on the article. No retained crash log identifies the cause. This exit is not
evidence that the onboarding crash recurred. In a separate onboarding stress run at SDK 7321b67c,
one of 68 iterations crashed with a Swift Array retain-count diagnostic; zero of 68 did without the
SDK. Twenty sanitizer-instrumented iterations produced no race report, with the reporting path
verified by a positive control. The crash remains unattributed.
