# Amendment 5: drawn-bitmap render limits and the pooled launch benchmark (REV-7480)

Written and committed before any run it governs: the optimised stack's launch benchmark and fix 3's
coverage re-check. Amendment 4 stands, except for its launch-cost section, which this file replaces.

## Why

Amendment 4's launch pair (c56841cc against b1c17bbe, 20 alternations, one Mac session) failed both
launch measures:

- First walk: 1.222 [1.044, 1.516].
- Launch main-thread: 1.153 [1.005, 1.344].

The measure varies 15–21 % between sessions. In the same session, no single fix step showed a cost.
The stack does add work at launch: fix 3 rendered up to 8 drawn bitmaps a walk on the main thread,
and on a cold first walk every one of them renders.

## Optimisation

Commit 3fd76c0b on `dev/session-replay-fix-bitmaps` (fix 3), merged forward into fixes 4 and 5:

- A walk renders at most 2 drawn bitmaps, down from 8.
- After its first drawn render, a walk renders another only while its elapsed time is under half its
  share of the main-thread budget. That share is `mainThreadBudget × minimumInterval`, so the
  threshold is 2.5 ms with the defaults.
- A skipped bitmap is sent as a placeholder and renders on a later walk. A rendered bitmap stays
  cached until its contents or size change.

The first drawn render of each walk is exempt from the time check. Without the exemption, a screen
whose walk always passes the threshold before reaching its drawn views would never get its bitmaps.
The 2-per-walk cap still bounds it.

## Launch benchmark

- **Pair:** base c56841cc against the optimised stack (fixes 3, 4 and 5 at their optimised heads,
  merged on c56841cc).
- **Measures:** as in amendment 4: first walk, launch main-thread (first 2 s), and per-walk.
- **Method:** two separate Revyl Mac sessions, each with 20 alternations, base and stack
  interleaved, each alternation a fresh test process.
- **Statistic:** pooled across both sessions. The ratio is the stack's median over all 40 stack
  alternations divided by the base's median over all 40 base alternations. The 95 % CI is a
  10,000-resample percentile bootstrap that resamples alternations within each session.
- **Gate:** first walk and launch main-thread each block when the pooled ratio exceeds 1.10 and its CI
  excludes 1. Per-walk keeps the same gate.

## Fix 3 coverage re-check

- **Purpose:** confirm that drawn bitmaps arriving a few walks late still improve the coverage app.
- **Arms:** base is the fix-2 coverage build (0c85f438), as in round cb3. New is
  `dev/session-replay-coverage-fix3o` at 9b020b21: the cb3 coverage head be3bae17 plus a cherry-pick
  of 3fd76c0b. Merging the fix branch instead would also bring in 91 files of newer upstream work, so
  the cherry-pick keeps the delta to the render limits alone.
- **Runs:** n = 10 per arm, the cb3 tours, fresh run names (`cb3o*`), seed 51697.
- **Scorer:** the session-correct scorer 0175476a.
- **Gate:** the cb3 primary (the thesis-coverage-bitmaps.md components) has a CI upper bound below 0.
- **Also reported:** the cb3 guard and the private-arm leak check.

## Decision

Fixes 3, 4 and 5 merge in order when all of the following pass:

- the pooled launch gates;
- the coverage re-check;
- amendment 4's g345s gates, unchanged. g345s runs on the pre-optimisation builds as amendment 4
  registered it.

Each merge goes through `Scripts/fork/ci-overlay.sh` on the optimised heads.
