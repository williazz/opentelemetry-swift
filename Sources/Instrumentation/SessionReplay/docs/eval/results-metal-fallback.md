# Results: a grey fill for Metal surfaces with no known colour

Preregistered in [thesis-metal-fallback.md](thesis-metal-fallback.md) (a668a83a). F is 3f633cdb; B, A1 and A2 are dd479d29. Scoring used viewer 7c2a14d4. At most 1 Revyl session ran at a time.

## Passes

| Measure | Estimate | 95 % CI | Bar | Verdict |
| --- | --- | --- | --- | --- |
| cashew all frames, F − B (primary) | −73.6 pp | [−75.2, −73.4] | upper < 0 | pass |
| wonderous all frames, F − B (primary) | −1.9 pp | [−2.3, −1.6] | upper < 0 | pass |
| Organic Maps surface per-screen, F − A1 | 0.00 pp | [−0.01, 0.00] | upper ≤ +0.5 pp | pass |
| Organic Maps all frames, F − A1 | 0.00 pp | [−0.80, +0.79] | upper ≤ +0.5 pp | reported only, A/A upper +0.80 |
| Organic Maps lag, F − A1 | +13 ms | [−30, +47] | upper ≤ +100 ms | pass |
| Organic Maps bytes per minute | 340.0 against 335.5 KB/min | | ≤ 1.10× A1 | pass |
| Fixture `metal` per-screen, F − A1 | −0.05 pp | [−0.08, −0.03] | upper ≤ +0.5 pp | pass |
| Fixture other-screen per-screen, F − A1 | 0.00 pp | [0.00, +0.02] | upper ≤ +0.5 pp | pass |
| Fixture all frames, F − A1 | 0.00 pp | [−1.38, +0.51] | upper ≤ +0.5 pp | reported only, A/A upper +7.29 |
| Fixture lag, F − A1 | −56 ms | [−175, +70] | upper ≤ +100 ms | pass |
| Fixture bytes per minute | 9.95 against 9.96 KB/min | | ≤ 1.10× A1 | pass |
| Same-Mac main-thread share, fix − base | 0.060 % against 0.060 % | 0.000 pp [−0.008, +0.006] | blocks above +0.5 pp with CI excluding 0 | pass |

3f633cdb merges onto `dev/session-replay`.

## Primary: cashew and wonderous

`eval/ci/run_eval.py` from `dev/session-replay-eval-ci` (c85b449b), `--apps cashew,wonderous --n 3 --sessions 1`. The measure is each run's mean `pixel_diff` over every frame of `motion-v1.csv`.

| App | B (dd479d29) | F (3f633cdb) |
| --- | --- | --- |
| cashew | 0.961, 0.958, 0.958 | 0.222, 0.224, 0.208 |
| wonderous | 0.906, 0.902, 0.904 | 0.882, 0.885, 0.886 |

- Both apps now send their Flutter view as `{"k":"p","bg":"e6e6e6","lb":"metal"}`, where B sent no `bg`.
- cashew is back to its pre-regression level: its motion-frame pixel diff is 0.086 (B 0.969), matching REVL-49673's c614f6f2 baseline.
- wonderous missed the predicted −85 pp. Its screens are dark, full-bleed imagery, so a grey fill differs from almost every pixel, as black did. Its motion-frame pixel diff of 0.908 is close to the 88.8 % the gap report measured with the grey placeholder before the regression, so the fix restores it and no more. Only drawing Flutter's content would do better, which a logs-only SDK can't do without the plugin.

## Guards

Organic Maps runs mo01–mo30 with seed 49821, A1 build 778dd11a, F build a188ffa0. Fixture runs mx01–mx30 with seed 49822, A1 build 689dade0, F build 936ac477. Both use `analyze_capped.py` and have n = 10 valid runs per arm.

- mo10 (A2) never left the location prompt, which is the arm-blind broken-tour rule, so it was re-run in its arm as mr01 (seed 49823). The batch runner wrote mr01's logs to the receiver's directory instead of the run's; they were copied into the run unchanged before scoring.
- A/A (A2 − A1) uppers: Organic Maps surface +0.02 pp, other +0.44 pp, all frames +0.80 pp, lag +31 ms. Fixture surface +0.04 pp, other +0.02 pp, all frames +7.29 pp, lag +26 ms.
- Both apps' all-frames guards are reported only, because their A/A uppers exceed +0.5 pp. Every other guard is gated and passes.
- Cloud main-thread share, reported only: Organic Maps +0.015 pp [−0.03, +0.07], fixture +0.01 pp [−0.04, +0.22].

## Same-Mac benchmark

The fixture was built from dd479d29 and 3f633cdb on one Revyl Mac with an iOS 27.2 iPhone 18 Pro Max simulator. The tour was `metal,sprite,scene,opengl` with `SURFACES_AUTO=6` and the eval profile, reinstalled before each run, ABAB, 10 runs per arm of 40 s.

| Arm | Main-thread share, median | KB/min, median |
| --- | --- | --- |
| base | 0.060 % | 2.90 |
| fix | 0.060 % | 2.96 |

The 2 % byte rise is the added `bg` field on the `metal` placeholder.
