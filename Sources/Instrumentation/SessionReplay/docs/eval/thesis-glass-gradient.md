# Test whether preserving a gradient under glass restores Potato Game

## Defect and prediction

The December 14 nightly compared [SDK 26d68013](https://github.com/williazz/opentelemetry-swift/commit/26d68013) with [reference f9fb0163](https://github.com/williazz/opentelemetry-swift/commit/f9fb0163) on viewer fb2ca01e. Potato Game still pixel diff rose from 0.620 to 0.795; its nontext counterpart rose from 0.583 to 0.794. Its game board paints glass over a gradient. The sampler ignores a gradient without a solid `bg`, finds a white shape below it, and bakes opaque white into the glass. The viewer then paints white over the gradient it already knows how to render. Neither the baseline nor the nightly tour carried a Metal placeholder or a clip path.

The candidate recognizes a gradient as a nonuniform backdrop rather than looking through it for a solid color. No new wire fields, settings or captured data. The predicted improvement is less error over the game board, not more SpriteKit detail. The December 14 nightly, its offline counterfactuals, and diagnostic n=3 controls are exploratory: none count in this gate.

## Fixed comparisons

- **H**: 26d68013, the integrated SDK before this fix. **N**: the same SDK with only this change. **G**: f9fb0163, the last-known-good Potato Game reference. Score every app with eval-ci bba6a4c0 and viewer fb2ca01e. Use traced builds from the same eval pipeline.
- **Potato Game**: ten tours each of H, N, G1 and G2. G1/G2 are separate tours of the identical G build. Compare N with H for efficacy and bytes; compare N with G1 for the quality guards. G2 − G1 calibrates the screen and lag guards.
- **Cashew and dotnetconf**: ten tours each of H1, H2 and N per app. Both H arms use the identical working head build, not the broken reference. These guard the earlier Metal and MAUI recoveries.
- **Materials coverage**: ten `cm1` tours per arm, H and N, using the same coverage fixture from eb101dc2. Use every region in the original tour, including screens matched by prefix. The primary component list and the other-region group are those of [the original materials thesis](https://github.com/williazz/opentelemetry-swift/blob/26d68013/Sources/Instrumentation/SessionReplay/docs/eval/thesis-coverage-materials.md).
- **Cost**: ten H/N alternations of `WalkBenchmarkTests` on the same Mac and simulator. Alternate which arm runs first. Report the bootstrap interval of the ratio of mean walk durations.

Interleave arms within each app in ten shuffled blocks of one tour per arm: seeds 51761 (Potato Game), 51762 (Cashew), 51763 (dotnetconf), and 51764 (`cm1`). Use at most two Revyl sessions/builds at once across this thread. Get ten valid tours per arm, not ten attempts. Retry infrastructure failures in the same arm. Independently of arm, reject an app tour with fewer than two distinct known video labels or known labels on under 30% of samples; record retries and rejections by arm. More than two rejected app tours in an arm invalidates that app comparison. Do not substitute old tours for missing ones.

## Decision rule

Use differences of medians (N minus reference) across independent runs, with 95% percentile bootstrap intervals, 10,000 draws: seed 51761 for apps, 49686/49687 for the two `cm1` strata, and 49101 for the benchmark. Pixel-diff units below are percentage points. Nothing merges unless the controls are complete and all binding checks pass.

1. **Primary:** Potato Game still pixel diff N − H must have CI upper bound below zero. Also report nontext still, motion, and the per-screen results. Potato Game motion N − G1 must have CI upper bound ≤ +0.50 pp.
2. **Preserve the two earlier fixes:** Cashew and dotnetconf still and motion pixel diff N − H1 must each have CI upper bound ≤ +0.50 pp. Dotnetconf N must retain median text recall ≥ 0.99 and screen agreement ≥ 0.95.
3. **Per-screen:** Use only screens the video actually reached. For each run take the mean pixel diff of motion-score samples matched to a video label within 250 ms, requiring at least three labeled video samples. The screen guard is CI upper ≤ +0.50 pp; report only when the in-round A/A upper exceeds that bar. A screen needs three reaching runs per compared arm; report missing coverage explicitly and do not treat insufficient data as a pass.
4. **Lag:** Use the per-run `summary.json` lag p50, with at least three matched events for a run and three contributing runs per compared arm. CI upper ≤ +100 ms, except when the in-round A/A upper exceeds +100 ms. If both Cashew control arms have zero matched events, mark its lag not applicable, not zero; otherwise insufficient observations are incomplete.
5. **Bytes and titles:** Per-app median replay log body bytes/min N/H ≤ 1.20, using H1 for the two guard apps. Sum `session.replay.*` body bytes over the time from first to last replay record. Compare runs losing the previously observed exact title (`Level Packs` on Potato Game, `Sessions` on dotnetconf) by one-sided Fisher exact test, requiring p ≥ 0.10 against the quality reference. Cashew uses a Flutter surface; report its title as not applicable only if neither H arm emits text. If a title unexpectedly becomes measurable on Cashew, report without claiming this guard passed.
6. **Materials and capture cost:** The upper CI for the N − H region pixel-diff change must be ≤ +0.50 pp for both the original materials component group and the other-region group. The same-Mac benchmark fails if the candidate/base ratio exceeds 1.10 and its CI excludes 1. Report main-thread time; it is not a gate.

Do not change the reference, screens, arm membership, thresholds, or merge rule after the first measured tour. A failed guard parks the candidate. Neither this round nor its results can promote the SDK; only the full nightly can do that.
