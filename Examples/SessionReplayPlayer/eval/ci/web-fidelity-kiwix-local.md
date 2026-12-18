# Four-app fidelity with a bundled Kiwix archive

**Prospective registration, December 18, 2026 UTC.** The [catalog-dependent round](https://github.com/williazz/opentelemetry-swift/blob/766af13b42d68ab2299b34c9f98fa19a0b7d9d86/Examples/SessionReplayPlayer/eval/ci/web-fidelity-kiwix-ready.md) stopped unmeasured when both attempts at slot 19 missed required screens. No old run or throwaway enters this comparison.

## Fixture

Use [the local fixture](https://github.com/williazz/opentelemetry-swift/commit/b22be6c6494e3262bd0e227bc9a577cae09c961d). Both Kiwix builds use the same [public maxi archive](https://download.kiwix.org/zim/wikipedia/wikipedia_en_ray-charles_maxi_2026-10.zim) in Kiwix's own bundled mode. Its archive ID matches the prior live tours. The library and download steps no longer apply. In three exploratory tours the reader opened the first article but the smaller toolbar displaced the contents button. After adjusting the contents and back taps, three new throwaways (A0, C, A1) completed 19 steps, both required screen checks, five documents and 10,998 body elements each. Independent film sampling found the grid and all three articles in each tour. No evaluation run uses a live Kiwix download.

## Method

Run ten new interleaved blocks of Firefox, Wikipedia, NetNewsWire and Kiwix. Each has two separate control sessions (A0, A1, same build per app, `26d68013c7109b63de6197b9d09927e0dbc82685`) and one candidate (`5c8f1d64af597832ec946bd69e40fcf38a4e34af`). Only the two Kiwix builds changed. Keep the viewer at `fb2ca01e6b6693ce0497e1daa1dd8066adb3fecd`, use unmasked replay with content images and touch timing, and retain the final default-privacy and native-walk evidence for the identical SDK. DuckDuckGo remains excluded, not passed.

Use the prior SHA-256 ordering with seed `47768-fidelity-kiwix-local-20261218`. Seal tools, schedule and pins before collecting; use a new private output root. Run at most two builds or sessions concurrently, back off at least five minutes on a rate limit, and retain all attempts. Replace an independently established infrastructure or tour miss once, in that slot. Do not replace a measured result or a missing replay on a reached page.

**Kiwix-only fallback:** if both attempts in a Kiwix slot fail to reach the loaded grid or first article, record the coverage failure, exclude the entire app, and finish the remaining three apps in their original order without renumbering or reusing its slots. This is not a pass for Kiwix. The other apps exercise the same selector mapping. No fallback for noisy estimates, poor scores, missing capture on a reached page or failures in another app. A second miss elsewhere stops the round.

Keep the [original measures and bars](https://github.com/williazz/opentelemetry-swift/blob/2fcc8e453bf40f8bdf4cf67f91ab0c776e25f231/Sources/Instrumentation/SessionReplay/docs/eval/thesis-web-field-privacy.md). At 2 fps compare mounted content with independently reached film regions. Missing playback costs 100% mismatch. Aggregate medians over reached states per run. Resample complete blocks jointly 10,000 times with seed `477681218`. Both A/A upper 95% bounds must be at most +0.50 pp on each included primary before opening candidate contrasts. Noisy primaries block release. Require the candidate-minus-pooled-control upper bound at most +0.50 pp for each primary and calibrated screen. Retain the native, lag, title, bytes/minute and same-Mac guards; report noisy or missing individual guards. No extra arms or revised bars.

| Artifact | SHA-256 |
| --- | --- |
| Public archive | `a0804b170cac5215edd673559fca430e07ef2ab4c4fe73a060fd37eab1b0b95e` |
| Kiwix build profile | `f81d05e40fa6bef2a4e63cd0055715c0a1c80550fe28738ee829a5cbd54d226a` |
| Kiwix scenario | `dd46f0203aa1e8b3698ad7c15c515ceedd0b9b3078f8b17348b198d1599f3793` |
| Scheduler | `5f7d662a58b99b3a9b0c30b4b197dbed3629fa3f31f80ac91fac33be4d508f7a` |
| Ordered CSV | `af7ecb841b0ea5868f6aff56e77aa01de80bd71f738ad9ea539252c47b9d17f5` |
| Web scorer with new fixture pin | `a45fb6545947cf2dcec48e43f1a507a67f1acdd1aa9e035ff2d9b8a91aa28d69` |
| Mounted viewer probe | `7aed3d8f32624c8e28fe52c6a9c459205ab9075bd1b3475adb712d005d4bedea` |
| Guard measurements | `972cf52997e87c89760c5d101495b93486f96ab1948acd700f20be51198afab6` |
| Block analysis | `1012fb4f25a12719024f693af30304190d3ec51cafb9af1bf2f6bd429ac34a3d` |
