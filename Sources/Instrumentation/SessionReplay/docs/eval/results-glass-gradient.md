# Potato Game: do not merge the gradient fallback

The [registered round](https://github.com/williazz/opentelemetry-swift/blob/785fe74f/Sources/Instrumentation/SessionReplay/docs/eval/thesis-glass-gradient.md) met its still-frame primary but failed its motion and bytes/min guards. The SDK change stays on its proof branch.

| Measure and comparison | Reference median | Candidate median | Change [95% CI] | Decision |
|---|---:|---:|---:|---|
| Still pixel diff vs integrated head | 79.16% | 56.89% | −22.28 pp [−22.45, −22.18] | Pass |
| Motion pixel diff vs last-known-good | 51.32% | 53.83% | +2.51 pp [−1.91, +4.44] | Fail: upper limit +0.50 pp |
| Game-screen pixel diff vs last-known-good | 57.97% | 54.06% | −3.91 pp [−4.05, −3.65] | Pass |
| Replay bytes/min vs integrated head | 200,080 | 257,851 | ×1.289 [1.110, 1.422] | Fail: ratio limit 1.20 |
| Lag vs last-known-good | 17 ms | 57 ms | +40 ms [−12, +66.5] | Pass |
| Same-Mac walk time | 2.734 ms | 2.420 ms | ×0.885 [0.758, 1.010] | Pass |

All four Potato arms scored ten valid tours. Title loss passed. The in-round A/A made collection, home, howto, levels and settings screen comparisons reported-only; there was no A/A exemption for whole-tour motion or bytes.

**Post-hoc timing check, not a gate change.** The median total emitted replay body size did not rise (454,254 bytes on H, 443,640 on N). Median capture span was 137.2 seconds on H versus 103.6 on N. The scripted action sequence took about 85 seconds on both; the last record came 55.0 seconds after the last action on H versus 20.7 seconds on N. A longer tail diluted H’s bytes/min. The registered rate and motion limits nevertheless failed.

Cashew and dotnetconf collected 30 valid tours each. Scoring stopped once the binding Potato failures were known (10 Cashew and 12 dotnetconf scores complete); `cm1` collected no tours. These are **not** passing guard lanes. No merge, replacement reference, threshold change or promotion followed this result.
