# Amendment 9: the guard round g14 with its own A/A (REV-7480)

Written and committed before any g14 run. Round g13 (amendment 8) failed both fixes on gated screens
whose CI upper bounds crossed +0.5 pp from one or two outlier runs or two run clusters at n = 10, with
no screen shifted across runs. The Captain ruled g13 a pilot: no merge from it, and no rule changed after
its data. Amendment 8's gates stand except where this file replaces them.

## Arms

| Arm | SDK | App builds (Wikipedia, Swiftfin, Pocket Casts) |
|---|---|---|
| A4 | 96072e22 (base) | 6670fa2d, 820fd05d, e9625d61 (the g12a builds) |
| A5 | 96072e22 (base) | the same builds, separate runs |
| F1b | 31be48f0, fix 1 | 0cbd6a60, 5890d39f, 130738b9 (the g13 builds) |
| F12b | e3d36a16, fixes 1 and 2 | 561a238a, 5865435b, 59a84034 (the g13 builds) |

This file changes no source; F1b and F12b keep the g13 builds. 10 runs per arm per app, the four arms
interleaved within each app, seed 51737, fresh run names `g14*`, viewer bundle v1cp, runner, scenarios
and scorer as in g13. One Revyl session or build at a time for the thread (the #9122 hold). g14 runs
after the coverage rounds `cm1b` and `cm2`.

## Reported-only screens and lag

A4 vs A5 is g14's A/A. A screen, an app median or an app's lag is reported only, not gated, when its
A/A CI upper bound exceeds its bar (+0.5 pp, +100 ms) in g14's A/A or in any earlier A/A at base
96072e22. g12a already lists Wikipedia `article`, `results` and lag; Swiftfin `home`, `item`, `media`,
`player`, `search`, `sign-in`; Pocket Casts `player`.

**Predicted noisy** (from g13, a prediction only; g14's A/A decides their status): Wikipedia `explore`,
Swiftfin `movies`, Swiftfin `search+keyboard`, Pocket Casts `discover`, Swiftfin `select-user`.

The reported-only list is written to this branch as an addendum before any F1b or F12b result is
compared.

## Screen reach

A frame counts toward a screen only in a run that reached that screen: at least 3 sampled frames of the
run's recording classified as that screen by OCR anchors (`video_label`, `screens-<app>.json`), not by
the scenario's step labels, which misfire when a tap misses. A run that did not reach a screen gives
that screen no value. Per arm, the number of runs that did not reach each screen is reported; a screen
reached by fewer than 3 runs in either compared arm is not estimable and is reported only.

## Gates

Per app, **fix 1** is F1b vs A4 and **fix 2** is F12b vs F1b, each with 95 % bootstrap CIs (10,000
resamples): app median CI upper ≤ +0.5 pp, each gated screen CI upper ≤ +0.5 pp, lag p50 CI upper ≤
+100 ms. Coverage primaries and guards (`cm1b`, `cm2`) and the same-Mac capture benchmark as amendment 8.
Bytes per minute and main-thread time are reported.

## Decision

A fix that passes merges by CREW.md (fix 2 only after fix 1). A gated screen that regresses is a real
failure: it is diagnosed, and this amendment is not changed.

## Addendum: g14 A/A result, committed before any F1b or F12b comparison

A4 vs A5 at 96072e22, 10 runs per arm per app, 0 exclusions, 0 infra failures, 0 retried steps, no
Swiftfin 503 losses. Reported-only is the union of this A/A and g12a's list (CI upper bounds past the bar
in bold where this A/A flagged them):

- **Wikipedia:** `article` (+1.51 [−3.22, **+6.81**]), `explore` (+0.49 [−0.51, **+1.00**]), `results`
  (g12a), `search+keyboard` (not estimable: reached by 0 runs in both A arms), and lag (g12a).
- **Swiftfin:** `home`, `player` (g12a; no frame in any g14 run), `item` (**+5.72**), `media` (**+7.01**),
  `movies` (**+0.54**), `sign-in` (**+1.80**), `search` (g12a), `movies+keyboard` (g12a).
- **Pocket Casts:** `discover` (**+1.01**), `player` (**+2.21**), `discover+keyboard` (not estimable: 1 and
  0 runs reached it).

Still gated: every app median (A/A uppers 0.00, +0.03, 0.00), Swiftfin lag (+44.0 ms upper), Pocket
Casts lag (+79.25), and every other screen, including Wikipedia `results+keyboard`, Swiftfin
`connect`, `search+keyboard` (+0.44), `select-user` (+0.07) and `connect-start`.

Of amendment 9's predicted noisy screens, the A/A flagged `explore`, `movies` and `discover`; Swiftfin
`search+keyboard` and `select-user` stay gated.

## Result (g14)

10 runs per arm per app, 0 exclusions, 0 infra failures, 0 retried steps. Gated with the list above.

| | Wikipedia | Swiftfin | Pocket Casts |
|---|---|---|---|
| Fix 1 (F1b vs A4) | pass | pass | pass |
| Fix 2 (F12b vs F1b) | pass | **fail**: `select-user` +0.03 [0.00, +3.65] | pass |

Fix 1, Swiftfin: app median +0.05 [0.00, +0.11]; `connect` +0.09 [+0.01, +0.15]; `select-user` +0.22
[+0.15, +0.23]; lag −38.8 ms [−96.5, +69.0]. Every gated screen's upper bound ≤ +0.47 pp in all three apps.

Fix 2's `select-user` failure, diagnosed: F12b runs 1.06–1.10 % ×5, then 3.94, 4.71 and 72.78. Each high
value is the share of the run's `select-user` frames taken after the server's poster backdrop loads.
Replay then draws the posters without the dark scrim the app lays over them (pixels off about 83 % on
those frames). The same frames, at the same 83 %, occur in the base arms (A4 g14sf29, A5 g14sf31) and
F1b; F12b's runs spent longer in that state. The scrim is missing on the base: a pre-existing capture
defect that fix 2 neither causes nor touches. Under this amendment it is still a failure, and fix 2
does not merge from g14.
