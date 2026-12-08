# Amendment 2: merge gates for the replay coverage fixes (REV-7480)

Written before any run it governs (guard rounds g1b–g5 and the capture benchmark). It replaces the
decision rules of the five coverage-fix theses and of `thesis-coverage-guards-amendment.md`; the
runs, exclusion and per-screen statistic of that amendment stand.

## Why

The A/A calibration (Wikipedia, build f6b3ab33 against itself, 20 runs per arm, none excluded) failed
the main-thread bar: +21.8 ms/min [−22.0, +103.7] against +86.9 (10 % of the 869 ms/min base median).
Per walk it also failed: +0.08 ms [−0.63, +0.57] against 0.51. On cloud simulators CPU contention
swamps a 10 % main-thread bar, so device main-thread time cannot gate a merge. Per-screen pixel diff
(0.0 [0.0, +0.00005]) and lag p50 (+1.0 ms [−65.8, +47.8]) passed with room.

## Gates

A fix merges when all hold:

1. Coverage-app primary (the fix's thesis): CI upper bound below 0.
2. Each guard app's per-screen pixel diff: CI upper bound ≤ +0.5 pp (20 runs per arm, launch-screen
   exclusion, `guard_compare.py`).
3. Each guard app's lag p50: CI upper bound ≤ +100 ms.
4. Capture cost: the per-walk capture benchmark below does not rise by more than 10 % with a CI that
   excludes 0. A fix that does is optimised before it merges.
5. Leak checks where the thesis has one: 0.

Device main-thread ms per minute and bytes per minute are reported per app, not gated.

## Capture benchmark

`UIKitCaptureSource.capture` timed per walk on a fixed view tree (UIKit and SwiftUI samples standing in
for the coverage app's screens: gradients, shape layers, drawn views, labels and stacks), with XCTest
`measure` on one Mac, base SDK and fix SDK alternating in one session, 10 alternations of each. The
effect is the ratio of the fix's median walk time to the base's; its 95 % CI is a percentile bootstrap
over the alternations (10,000 resamples). Reported for every fix.

## Fix 1

Its fresh round (g1b) and benchmark run on a head that caches each gradient layer's wire gradient,
keyed on colours, locations, start and end points and type, so an unchanged gradient is not read
again on each walk.
