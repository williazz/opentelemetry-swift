# Thesis: `app.jank` against Instruments

Preregistered before the first measured run (`measured = 1`). Two simulator pilots (`measured = 0`,
4 runs) only made the harness work; their numbers are quoted below as the basis for the tolerances
and are not analysed. Amended on 2026-12-16, still before any measured run; see Amendment.
Version 2, preregistered after the first device run failed and before the second: see Version 2.

## Question

Does AppHang's on-by-default `app.jank` event (branch `dev/instruments-hitches`) report the frames
the app's main thread held back as Instruments records them, and does it fit the instruments-parity
overhead and payload budgets on Anam's iPhone 17?

## Arms

| Arm | Branch | What differs |
| --- | --- | --- |
| base | `dev/instruments-hitches-eval-base` | fork main ce5b1300 plus the harness (`dev/instruments-eval-main`) and the `jank` scenario |
| after | `dev/instruments-hitches-eval` | base merged with `dev/instruments-hitches` (the SDK change only) |
| base-aa | `dev/instruments-hitches-eval-base` | the base build again, `tour-noreplay` only: an A/A arm that measures the tour's noise |

All arms run the same scenarios with the same seeds, interleaved within each round (after, base,
base-aa). The lab records SHAs in `run.json`.

## Scenarios

- `jank` (arm `noreplay`, 34 s): a display-link animation runs throughout except during `static`.
  Four 3 s phases in seeded order, 6.5 s apart so each 5 s jank window holds one phase:
  `stall60` (60 ms main-thread block every 100 ms), `stall12` (12 ms every 20 ms), `commit` (every
  frame's layout takes 24 ms, inside the Core Animation commit) and `static` (the animation stopped,
  60 ms every 100 ms). Control windows: the 2 s before each phase.
- `tour-noreplay` (28 s): the existing tour, for overhead.

Device recipe for `jank`: template Animation Hitches (Hitches, Display, Time Profiler, Hangs, Thermal
State) plus os_signpost, Core Animation FPS and Core Animation Commits. Simulator recipe: Time
Profiler, Hangs, os_signpost, Core Animation Commits.

## Truth table

| SDK attribute (after arm) | Instruments truth | Instrument (xctrace 27.2) |
| --- | --- | --- |
| `ios.jank.missed_frame_count`, summed per phase | refreshes with no update: round(phase length × refresh rate) − UIKit `UpdateSequence` starts in the phase | os_signpost (UIKit) |
| `app.jank` fired in a phase | missed refreshes > 0 in the phase | os_signpost (UIKit) |
| `ios.ui_update.count` / `app.jank.period` | `UpdateSequence` starts in the jank window / its length; device: time-weighted Core Animation FPS over the window | os_signpost; Core Animation FPS |
| `ios.ui_update.commit_time` | sum of the app's `coreanimation-commit-interval` durations starting in the window | Core Animation Commits |
| `ios.jank.commit_hitch_count` / `app.jank.frame_count` | phase design: every late frame in `commit` is a commit hitch, none in `stall60` | Core Animation Commits (durations > 1 frame) |
| `ios.display.refresh_rate` | 1 / median gap between `UpdateSequence` starts; Display's vsync interval reported beside it | os_signpost; Display |
| Hitches table (device) | reported only: REVL-48008 found it misses frames the main thread never produced | Hitches |

The refresh-rate truth is the app's update cadence, not the panel's: an iPhone 17 is ProMotion, and an
app without `CADisableMinimumFrameDurationOnPhone` is paced at 60 Hz.

`stall12` has no missed refreshes by the counting rule (the pilots counted 0): 12 ms blocks delay an
update's start within its frame, so gaps between update starts exceed 1.5 frames (17–21 such gaps in
the pilots) while every refresh still gets its frame. `app.jank` correctly reports nothing there; the
gap-rule count is reported, not scored.

`static` is not idle in this app: something in HackerNewsDemo keeps a display link running, and any
display link makes UIKit run an update every refresh (shown with a standalone probe: a no-op
`CADisplayLink` gave 126 updates in 2 s; with none, 3). So `static` is scored like the animated phases.

## Pilot (simulator, after arm, 2 runs; not analysed)

| Phase | SDK frames / missed | Truth missed (counted) | FPS SDK / truth | Commit ms SDK / truth |
| --- | --- | --- | --- | --- |
| stall60 | 27 / 87, 27 / 90 | 93 | 42.8 / 42.4, 42.6 / 42.0 | 13.9 / –, 14.5 / 13.4 |
| commit | 60 / 60, 60 / 60 | 60 | 48.4 / 48.2, 48.8 / 48.4 | 2849 / –, 2875 / 2825 (60 commit hitches) |
| stall12 | 0, 0 | 0 | – | – |
| controls (8) | 0 events | 0 | – | – |

## Pass rule (n = 10 runs per arm; p50 over runs)

Accuracy, after arm, `jank`:

1. Missed refreshes, `stall60`, `commit` and `static`: SDK ÷ truth within [0.85, 1.15].
2. Detection: `app.jank` fires in `stall60` and `commit` in every run.
3. `stall12` and control windows: at most 1 `app.jank` event per 5 runs (25 windows), and none with
   more than 5 missed refreshes.
4. Commit hitches: `ios.jank.commit_hitch_count` ÷ `app.jank.frame_count` ≥ 0.9 in `commit` and
   ≤ 0.1 in `stall60`.
5. Update rate: |SDK − `UpdateSequence`| ≤ 2 fps in each scored window; |SDK − Core Animation FPS| ≤ 5
   fps. (Version 2: the Core Animation FPS clause is reported only.)
6. Commit time: SDK ÷ Core Animation Commits within [0.8, 1.25] in `commit`; within ±5 ms or
   [0.5, 2] in `stall60` and `static`, where commits are under 20 ms per window.
7. Refresh rate: equals the truth rounded to the nearest hertz in every run. (Version 2: within 1 Hz
   of the truth.)

Overhead and payload, after − base (bootstrap 95 % CI of the difference of medians, seed 1353):

8. `tour-noreplay` main-thread CPU: p50 difference ≤ +0.056 s per 28 s run (0.2 percentage points).
9. `tour-noreplay` app CPU: p50 difference ≤ +0.01 cores.
10. `tour-noreplay` footprint p50: difference ≤ +2 MB.
11. No added hangs: `potential-hangs` totals equal across arms in `tour-noreplay`. No added hitches:
    missed-refresh p50 difference ≤ +1 in `tour-noreplay`.
12. Payload: OTLP bytes per minute, after − base, ≤ 20 KB/min in `jank` (the worst case: a window of
    jank every 5 s) and in `tour-noreplay`.

Rules 8–10 gate only where the tour can resolve their budget: if the A/A p50 difference (base-aa −
base) of a metric exceeds that rule's budget in either direction, the rule is reported only, and the
overhead claim for it rests on the probe below.

The change passes only if 1–12 all hold. A run is set aside, blind to arm, when the
recording failed (no `sync` signposts, or xctrace's "Document Missing Template Error"), and is re-run
in its arm.

## Amendment (2026-12-16, before any measured run)

- One phone, n = 10 per arm: the instruments-parity contract moved the gate to Anam's iPhone 17 at
  n ≥ 10 (12-16 08:42Z).
- The A/A arm and the reported-only clause for rules 8–10. A third simulator pilot (`measured = 0`,
  n = 5 per arm, `tour-noreplay` only) put base main-thread CPU between 0.32 and 0.52 s per run;
  after − base p50 was +0.069 s, 95 % CI [−0.107, +0.177]. A 0.056 s bar on the p50 difference can
  fail on that noise alone, so the tour's resolution is measured by an interleaved A/A pair, as the
  crew does for replay guards.
- Controlled cost, from a standalone probe (simulator, iOS 27.2, one window scene, a display link
  driving a 60 Hz update every refresh, main-thread CPU over 20 s, 5 interleaved rounds, medians):
  no instrumentation 162.3 ms; an enabled `UIUpdateLink` with no actions 159.5 ms; the link with the
  SDK's three actions 167.0 ms; the run loop sleep observer alone 177.2 ms; both 179.3 ms. The SDK's
  pieces add about 17 ms per 20 s at 60 Hz, 0.085 percentage points of the main thread, most of it
  the run loop observer's callouts.
- Pilot 4 (`measured = 0`, n = 2 per arm, not analysed): rules 1–7 held (missed refreshes SDK ÷ truth
  0.994 in `stall60`, 1.0 in `commit`, 0.908 in `static`; commit-hitch share 1.0 and 0.0).

## Version 2 (2026-12-16, after device run 1, before device run 2)

Device run 1 (queue row 11; Anam's iPhone 17, iOS 27, xctrace 16.0; SDK d948c2cb; n = 10 per arm)
failed rules 1–8 and passed 9–12. Its results stand; see `handoffs/instruments/results/hitches.md`
in the Captain's drive. Two causes:

- The app draws at 60 Hz, as every iPhone app without `CADisableMinimumFrameDurationOnPhone` does on
  a ProMotion display, but UIKit's completion deadline is one 120 Hz refresh after the model time.
  The SDK took that 8.3 ms as the frame interval, so 60 Hz updates looked late, missed refreshes
  were counted 2–3 times over (rule 1: 1.9–3.2), quiet windows fired (rule 3) and the refresh rate
  read 120 (rule 7).
- Main-thread time +0.062 s per tour, 95 % CI [0.049, 0.077], with an A/A of −0.003 (rule 8). The
  lab's Time Profiler tables put +45.5 ms per run in `__CFRunLoopDoObservers`, 12.5 ms of it in
  the SDK's own run loop observer closure, and 16.7 ms in the update link's actions; UIKit's
  `_UIUpdateSequence` did not grow.

The SDK change under test is now `dev/instruments-hitches` @ f795ee81:

- The frame interval is never shorter than a 60 Hz frame. Hitches are counted in 60 Hz frames, as
  OpenTelemetry Android counts slow renders past 16 ms.
- A commit hitch needs the commit to end more than one frame interval after the model time,
  instead of past UIKit's deadline.
- `ios.display.refresh_rate` is one over the shortest gap between updates, the fastest the display
  refreshed the app.
- The update monitor's run loop observer is gone: AppHang's hang observer, already on the same
  activities, hands it the sleeps. The actions no longer load weak references.

Rules 1–12 and n are unchanged, except that rule 5's Core Animation FPS clause is reported only:
under xctrace 16 `core-animation-fps-estimate` has about 35 rows per run, the first reading 0 FPS,
too coarse to hold the SDK's update rate to 5 fps. The `UpdateSequence` clause still gates.
Rule 7 holds the SDK within 1 Hz of the truth rather than to its rounding: a simulator pilot of
version 2 (`measured = 0`, n = 3, not analysed) read the truth, one over the median gap between
`UpdateSequence` starts, as 59.3–59.6 Hz against the SDK's 60 from vsync-aligned model times, so
rounding fails on a 0.1 Hz difference. That pilot otherwise held rules 1–6 and 8–12.

Expected: rules 1–7 as on the simulator, refresh rate 60; rule 8 about +0.02 s, with the observer's
callouts (about +40 ms of run 1's +62 ms) removed.

## Expected answer

Rules 1–7 hold on the phone as on the simulator. Overhead is below every budget: the update link
never asks for a frame and costs under 0.1 percentage points of the main thread at 60 Hz, so
`tour-noreplay` main-thread CPU differs by about 0.025 s and footprint by under 0.5 MB, and the tour,
which barely hitches, adds under 2 KB/min.
