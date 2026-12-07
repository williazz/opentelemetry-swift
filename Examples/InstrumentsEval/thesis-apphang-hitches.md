# AppHang hitch counting: preregistered pass rule

Written before any after-arm run. Before: `dev/instruments-eval` at 8d55c38f (AppHang as on fork main: busy rate only, `jitterBusyRate` 0.5, `jitterPeriod` 1 s). After: the same plus the AppHang fix, with the demo setting `jitterHitchTimeRatio` 0.01 (Apple's 10 ms/s "critical" line). Scenarios `jitter`, `hang`, `anr`, `tour-on`, n = 10 runs per scenario per arm, on two Revyl Macs (Xcode 27.2, iPhone 18 Pro Max, iOS 27.0), each round running both arms.

## Pass rule

1. Jitter recall: in the after arm, `device.jitter` fires in at least 9 of 10 runs in each busy phase: 60/100, 30/100 and 12/20 ms.
2. Jitter precision: in the after arm, `device.jitter` fires in at most 1 of the 30 control windows.
3. Hitch count: in the after arm, for each busy phase, the p50 over runs of (sum of `device.jitter.hitch_count` over the phase's events) / (Instruments hitch count in the phase) lies in [0.5, 1.25]. An undercount is expected: the first event of a phase fires on its first hitch, and an event reports at most one period.
4. Baseline: the before arm reproduces REVL-48008, firing in the 60/100 phase only.
5. No regression: the hang scenario keeps recall 50 of 50 and a start error p50 at or below 1 ms in both arms, and the anr scenario gives `device.anr` in 10 of 10 runs in both arms.
6. Overhead: `tour-on` main-thread CPU per run, after minus before, has a p50 difference at or below +0.05 s.

The fix passes only if 1, 2, 3, 5 and 6 all hold. If 4 fails, the comparison is reported as unreliable.
