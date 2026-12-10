# Thesis: SwiftUI images under what their host draws over them (REV-7480)

Written and committed before any run it governs (round `sc1`). The pilot `ps1` (2 runs per arm, reported
only) shaped the metric.

## Defect and cause

Swiftfin's user picker lays `Color.black.opacity(0.9)` over its poster wall
(`SelectUserView.splashScreenBackground`: `ImageView(...).overlay { Color.black.opacity(0.9) }`). Replay
captures the scrim as a full-screen `000000e5` shape but draws every SwiftUI display-list image run above
all of its host's layers, so the posters land on the scrim: pixels off 43–83 % on those frames in `ps1`'s
base runs, 1.5–1.6 % in its fix runs. Round g14 failed fix 2 on this defect (`thesis-coverage-guards-amendment-9.md`).

## Change

An image run that a SwiftUI image layer draws takes that layer's place in paint order, so what the host
draws after it stays over it; runs with no layer of their own stay on top. Index-keyed records (images,
animated sources, visit indices) move with their wireframes. No wire or viewer change.

## Arms

| Arm | SDK | Builds (Wikipedia, Swiftfin, Pocket Casts) |
|---|---|---|
| A1 | `dev/session-replay` dd479d29 | b049c3d8, b05acaa4, 1b9d8cd1 |
| A2 | dd479d29 | the same builds, separate runs |
| F | `dev/session-replay-fix-swiftui-image-order` 5ef66862 (this file adds no source) | ed15c8e4, 00e5c716, a0d1288c |

10 runs per arm per tour, the three arms interleaved, seed 51739, fresh run names `sc1*`, viewer v1cp,
scorer eb101dc2 with the g14 reach rule (`guard_compare.g14.py`), one Revyl session or build at a time.

## Primary

Tour `swiftfin-scrim`: steps 0–4 of `scenario-swiftfin.json` at 56598b95, with step 3's wait set to 20 s,
so the poster wall shows for about 18 s before step 4 opens the sign-in sheet.

Per run, the median pixel diff (`motion-v1-v1cp.csv`) over **poster-wall frames**: frames after step 3's
tap and before step 4's whose recording's backdrop band (rows 12–40 % of the height) has mean luminance
above 4 (black picker ≈ 1, poster wall behind the scrim ≈ 12 in `ps1`). The selection reads only the
recording, so it is the same for every arm. A run with fewer than 10 such frames gives no value and is
counted per arm. Effect F − A1, 95 % bootstrap CI over 10,000 resamples. **Merge needs its upper bound
below 0**, with A2 − A1 reported as the primary's A/A.

## Guards

Wikipedia, Swiftfin and Pocket Casts on their g14 scenarios. A1 vs A2 is the in-round A/A: a screen, app
median or lag whose A/A CI upper bound exceeds its bar (+0.5 pp, +100 ms), or that did in g12a or g14 at
96072e22, is reported only. The list is committed as an addendum before F is compared. Gates, F vs A1 per
app: app median and each gated screen CI upper ≤ +0.5 pp, lag p50 CI upper ≤ +100 ms. Same-Mac capture
benchmark (amendment 2), dd479d29 → 5ef66862, ratio above 1.10 with a CI excluding 1 fails. Bytes per minute
and main-thread time are reported.

## Prediction

The primary falls by tens of points (43–83 % to about 1.5 %). Screens with SwiftUI images under overlays,
such as Swiftfin's item header, may improve; other screens stay within noise.

## Addendum: sc1 A/A and scorer patch (committed before any F comparison)

All 120 runs collected, none lost to infrastructure; A1 and A2 have 10 runs per tour, 0 exclusions, 0 retried
steps. F arms are scored but not compared.

**Scorer patch.** dd479d29 captures web views (b3c7a239), so Wikipedia and Pocket Casts runs carry
\`session.replay.web\` records, which the scorer's player copy treated as frames without a viewport and crashed on
(\`wireframes.js:57\`) in every arm. Every sc1 run, all arms and tours, is scored with this one-line patch to the
player copy \`buildTimeline\`; no wire, viewer or metric change:

    +      if (record.eventName !== EVENTS.snapshot && record.eventName !== EVENTS.mutation) continue;

All 160 Swiftfin outputs, which carry no web records, are byte-identical with and without it.

**Primary A/A.** A2 − A1 = 0.00 [0.00, 0.00]; every A1 and A2 run gives a value (median 82.91 % over 562–579
poster-wall frames per run).

**Guard A/A, CI upper above its bar:** Wikipedia article, explore, results; Swiftfin item, media, select-user;
Pocket Casts discover, player. No app median or lag. Not estimable: Wikipedia search+keyboard, Swiftfin
movies+keyboard, Pocket Casts discover+keyboard.

**Reported only in F vs A1** (union of g12a, g14 and this A/A):

| App | Reported only |
|---|---|
| Wikipedia | article, explore, results, search+keyboard, lag |
| Swiftfin | home, item, media, movies, movies+keyboard, player, search, sign-in, select-user |
| Pocket Casts | discover, discover+keyboard, player |

**Gated:** every app median; Swiftfin and Pocket Casts lag; Wikipedia languages, privacy, results+keyboard,
search, topics, welcome; Swiftfin connect, connect+keyboard, connect-start, search+keyboard, sign-in+keyboard;
Pocket Casts create-account, notifications, podcast, podcasts, profile, settings, suggestions, topics, welcome.
The primary gates separately (F − A1 upper below 0).

## Addendum: demo-server failures as infra retries (decided after seeing F)

The F comparison failed one gate, Swiftfin lag p50: −27.5 ms [−121.5, +389.0] against +100 ms. Diagnosis found
three tours (sc1sf07 F, sc1sf13 F, sc1sf08 A2) stuck at Connect behind an in-app demo-server error (503, network
connection lost), each left with a single lag event, the launch transition. The Captain ruled these infra
failures, the same class as a Cloudflare 429. **This rule and the replacement were decided after seeing the F
data.**

**Rule, applied by script to every Swiftfin run in both tours and all arms, blind to arm:** a run is a connect
failure when its recording's OCR contains "status code was unacceptable" or "network connection was lost", or
when no frame in its \`frames.csv\` carries a label other than connect-start, connect, connect+keyboard or
unknown. Each such run is re-run in its own arm with the same build and seed slot, named \`sc1r*\`, and counted
as an infra retry; a replacement that also fails is re-run, at most three attempts. Every sc1 gate is then
recomputed on the replaced set. The fix merges only if all pass; a lag failure that remains is a real failure.

Both original and replaced results are listed below.

## Result

The rule flagged four runs, each by both clauses: sc1sf07 (F), sc1sf08 (A2), sc1sf13 (F), sc1sc16 (primary, F).
The other 56 Swiftfin runs matched neither clause. Each flagged run was re-run once in its arm and came back
clean (sc1rsf07, sc1rsf08, sc1rsf13, sc1rsc16), giving 4 infra retries. The demo server reset at 11:00Z,
between the originals (07:06–08:08Z) and the replacements (13:56–14:41Z). Its Home screen then gained rows, so
the replacements reach `home` and `player` and log 10–11 lag events. Three F runs and one A2 run are affected;
no A1 run is.

| Measure | Original | Replaced | Gate |
|---|---|---|---|
| Primary F − A1 | −81.30 [−81.30, −81.30] | −81.30 [−81.30, −81.30] | pass |
| Primary A2 − A1 | 0.00 [0.00, 0.00] | 0.00 [0.00, 0.00] | A/A |
| Swiftfin lag p50 (ms) | −27.5 [−121.5, +389.0] | −27.5 [−121.5, +66.75] | fail → pass |
| Swiftfin app median | −0.16 [−0.73, −0.04] | −0.16 [−0.70, 0.00] | pass |
| Swiftfin connect | −0.01 [−16.64, +0.02] | −0.01 [−0.02, +0.03] | pass |
| Swiftfin connect+keyboard | +0.04 [−0.08, +0.08] | 0.00 [−0.08, +0.08] | pass |
| Swiftfin sign-in+keyboard | −0.76 [−0.77, −0.70] | −0.75 [−0.77, −0.71] | pass |

Unchanged and passing: Wikipedia and Pocket Casts, every gate including Pocket Casts lag +2.3 [−34.0, +42.8];
Swiftfin connect-start and search+keyboard. Reported-only Swiftfin, replaced: media −10.46, item −2.35, movies
−2.33, sign-in −1.77, select-user +0.03. Main-thread +18.1 [−47.0, +119.6] ms/min, bytes +512 B/min.
Capture benchmark (run 48476090285): ratio 1.008 [0.993, 1.034]. Every gate passes on the replaced set, so the
fix merges.
