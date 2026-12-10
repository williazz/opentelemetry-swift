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
