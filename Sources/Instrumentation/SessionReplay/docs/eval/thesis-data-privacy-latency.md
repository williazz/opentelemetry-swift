# Thesis: Data & Privacy appears late and the Next tint stays stale (REV-7472 b and e)

Preregistered 2026-12-08, before the batch it governs. It follows `thesis-data-privacy-2.md` amendment 8. Gates and controls match that amendment except where noted.

## Defects

- **b:** after the tap on the onboarding page that opens Data & Privacy, the replay shows the page's title 1.47 s after the tap (p50, 58 `b6` runs; p10 1.44 s, p90 1.90 s). The recording shows the page about 0.4 to 0.55 s after the tap: the first 4 Hz frame labelled `privacy` comes 0.44 s (p10) to 0.55 s (p50) after the tap. That frame is the floor.
- **e:** the previous page's blue Next tint stays on screen 1.21 s after the tap (p50, 60 `b6` runs).

## Mechanism (batch `wbe`, 4 runs of the control build)

The onboarding pages are one SwiftUI host. The tap makes the host render the new page. The walk at about +0.18 s starts a new read of its display list. On types the process hasn't reflected before, a single item costs 12 to 19 ms. The per-walk budget is 6 ms, checked between items, so each walk reads about one item. Walks come every 0.25 s, so the read finishes at +1.19 s, after about 62 ms of reading spread over five walks. Until then the host's previous runs stand in, which is e. When the read finishes, it describes the render from +0.18 s, which the page's fade had not yet reached, so the title is absent. The next walk, at +1.44 s, reads the current render in 3 ms, and the title appears, which is b. Other SwiftUI hosts on the screen go unread while the budget is spent.

## Change

- A walk that leaves a SwiftUI read unfinished for want of budget brings the next walk forward to 50 ms after it. Walks reached without budget count too. The main-thread budget bucket still holds walks back once it is spent, so the change moves reading earlier without letting it exceed the 2 % budget for long.
- A read that finishes after the host has rendered again goes on, while budget remains, to read the new render. The runs it returns are then not a render behind.

## Arms and batch

`c0` is the control: `dev/session-replay` ee6cd7d9 with the trace commits (`dev/session-replay-dp-latency-trace` 9c553e8d), Wikipedia build 4067db9c. `be1` is the change on that build's trace twin. Each arm gets 12 runs, interleaved, with seed 51500, `SESSION_REPLAY_SWIFTUI_BUDGET_MS=6` and `SESSION_REPLAY_TRACE=on`. Unlike amendment 8, the controls come from the same batch rather than pooled `b6` runs: the base moved from `b6`'s to ee6cd7d9.

## Gates (all must pass to merge)

1. **Primary, latency:** the median difference `be1` − `c0` in `b_ms` (title shown, runs where it is shown) and in `e_ms` (stale tint gone). Each must have a 95 % bootstrap CI upper bound below 0. The target is the 0.4 s floor. Each arm's median distance above 0.4 s is reported, but reaching the floor is not a gate.
2. **Pixel diff on the affected screen:** mean per-run pixel diff over motion samples whose recording frame is labelled `privacy` (viewer `v1wt`), with the median difference CI upper bound below 0.
3. **Title loss:** runs that never show the title before the next tap. `be1` may not exceed `c0` at Fisher one-sided α = 0.1.
4. **Same-Mac benchmark:** `WalkBenchmarkTests` with base ee6cd7d9 against the change, interleaved. A rise in mean walk cost of more than 10 % with a CI excluding 1 blocks.
5. **Bytes/min:** the median ratio no more than +20 %.
6. **Other screens (CREW.md guard):** the pixel diff over every other labelled screen, with CI upper bound below +0.5 pp.
7. **Lag (CREW.md guard):** the replay's lag behind the recording, p50 difference, with CI upper bound below +100 ms.

## Reported, not gated

Walk p95, walks per minute, main-thread milliseconds per second from the trace, dropped frames per minute, and startup and session pixel diff.
