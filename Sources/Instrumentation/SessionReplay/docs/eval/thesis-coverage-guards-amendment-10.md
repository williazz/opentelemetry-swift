# Amendment 10: fix 2's guard round g15 on the scrim-fixed head (REV-7480)

Written and committed before any g15 run. Fix 2 (masks) failed g14 on Swiftfin `select-user` from a
base defect: replay drew SwiftUI images over the scrim their host lays on them. That fix merged as
05cbc0e4 (`thesis-swiftui-image-order.md`, round sc1). Per the Captain, fix 2 reruns as g15 on the new
head with interleaved A/A arms at n = 10 per app. Amendment 9's gates stand except where this file
replaces them. Fix 2's coverage result (`cm2`) is unchanged and not rerun.

## Arms

| Arm | SDK | App builds (Wikipedia, Swiftfin, Pocket Casts) |
|---|---|---|
| A6 | 05cbc0e4 (base) | ed15c8e4, 00e5c716, a0d1288c (sc1's F builds; their SDK, 5ef66862, differs from 05cbc0e4 in docs only) |
| A7 | 05cbc0e4 (base) | the same builds, separate runs |
| F2 | cd2abd54, fix 2 merged onto 05cbc0e4 | built for g15, pins verified before any run |

10 runs per arm per app, the three arms interleaved within each app, seed 51740, fresh run names `g15*`,
viewer bundle v1cp, runner, the g14 scenarios, scorer eb101dc2 with sc1's player patch (records that
are neither snapshot nor mutation are skipped), and `guard_compare.g14.py` with the reach rule. One
Revyl session or build at a time for the thread (the #9122 hold).

## Standing rules from this round

- **App-server failure is an infra retry.** A run is a server failure when its recording's OCR (1 fps,
  plain and contrast-boosted frames) shows an error dialog ("status code was unacceptable", "network
  connection was lost"), or when it never leaves the app's first screen (no frame labelled outside its
  start and connect screens, or the app's welcome screen with no later screen). The rule is applied by
  script to every run, blind to arm. Each such run is re-run in its own arm, same build and seed slot,
  as soon as it is found, up to three attempts, and counted as an infra retry.
- **Lag needs three events.** A run with fewer than 3 lag events gives no lag value. Per arm, the count
  of runs without one is reported.

## Reported-only screens and lag

A6 vs A7 is g15's A/A. A screen, an app median or an app's lag is reported only when its A/A CI upper
bound exceeds its bar (+0.5 pp, +100 ms) in g15's A/A or in g12a, g14 or sc1. That prior list:

- **Wikipedia:** article, explore, results, search+keyboard, lag.
- **Swiftfin:** home, item, media, movies, movies+keyboard, player, search, sign-in, select-user.
- **Pocket Casts:** discover, discover+keyboard, player.

The full list is written to this branch as an addendum before any F2 result is compared.

## Gates

Per app, F2 vs A6 with 95 % bootstrap CIs (10,000 resamples): app median CI upper ≤ +0.5 pp, each
gated screen CI upper ≤ +0.5 pp, lag p50 CI upper ≤ +100 ms. Same-Mac capture benchmark 05cbc0e4 →
cd2abd54: a ratio above 1.10 with a CI excluding 1 fails. Bytes per minute and main-thread time are
reported.

## Decision

Fix 2 merges by CREW.md, with the viewer's `cp` support merged onto `dev/session-replay-viewer`, when
every gate passes. A gated measure that regresses is a real failure: it is diagnosed, and this amendment
is not changed.

## Addendum: g15 A/A, committed before any F2 comparison

F2 builds at cd2abd54: Wikipedia b96b3c32, Swiftfin 2d69307e, Pocket Casts 75bc1e9d. 90 runs (15:03–18:13Z),
10 per arm per app. The server-failure rule, applied blind to arm, flagged none, so there were 0 infra retries
and 0 exclusions. No A6 or A7 run had fewer than 3 lag events.

A7 − A6, CI upper past its bar: Wikipedia article (+8.86), explore (+3.73), results (+2.54); Swiftfin media
(+1.71), search (+0.88); Pocket Casts player (+1.54). Every one is already on the prior list. Wikipedia lag's
upper is +100.0, which does not cross the bar, and it is on the prior list. No app median or gated lag crosses.
Not estimable: Wikipedia search+keyboard, Swiftfin movies+keyboard, Pocket Casts discover+keyboard. Swiftfin
player was not reached in any A run.

**Reported only in F2 vs A6** (unchanged from the prior list):

| App | Reported only |
|---|---|
| Wikipedia | article, explore, results, search+keyboard, lag |
| Swiftfin | home, item, media, movies, movies+keyboard, player, search, select-user, sign-in |
| Pocket Casts | discover, discover+keyboard, player |

**Gated:** every app median; Swiftfin and Pocket Casts lag; Wikipedia languages, privacy, results+keyboard,
search, topics, welcome; Swiftfin connect, connect+keyboard, connect-start, search+keyboard, sign-in+keyboard;
Pocket Casts create-account, notifications, podcast, podcasts, profile, settings, suggestions, topics, welcome.

## Result (g15)

Fix 2 fails two gated measures and does not merge from g15. Values are F2 − A6.

| | Wikipedia | Swiftfin | Pocket Casts |
|---|---|---|---|
| Gates | **fail**: `results+keyboard` −0.055 [−0.490, +0.610] | **fail**: lag p50 −11.0 ms [−113.0, +107.5] | pass |

Every other gated measure passes; app medians are 0.000 in all three apps. The capture benchmark (run
48572498245) gives a ratio of 1.013 [0.990, 1.031].

Diagnosis (no rule changed):

- **Wikipedia `results+keyboard`.** The screen is bimodal in every arm, with plateaus near 20.7 % and 21.6 %. Each
  run's median lands on whichever plateau holds more of its frames, which depends on how long typing took. Fix 2
  moves neither plateau (pooled A6 20.69 / 21.61, F2 20.71 / 21.71). Runs on the upper mode: A6 4/10, A7 1/10,
  F2 4/9. At n = 9 the F2 median falls on the gap between modes. The A/A lower bound of −0.627 showed this
  swing, but the bar checks only the upper bound.
- **Swiftfin lag.** The F2 median (114.5 ms) is below A6's (125.5 ms), and F2's spread is narrower. A6 holds three
  runs near zero and one at 554.5 ms, so resamples toward its low runs lift the difference past +100. Every run
  logged 8–11 lag events, and the server-failure rule flagged none. Per-transition medians track the A arms,
  except connect→select-user (+351 ms over the pooled A median, 8 values, permutation p = 0.14).
- **Wikipedia g15wk07 (F2).** The app crashed back to the home screen on the Languages → Topics tap at
  about 14.7 s, and the known-label minimum excluded the run, leaving F2 at n = 9. The same crash appears at the
  same step in earlier rounds' base and fix arms (g345wk07, g5wk23, g12fwk16, g13wk07).
