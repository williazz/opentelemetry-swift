# Thesis: CPU, concurrency and energy counterparts against Instruments

Written before the first measured run. Scored by `score/cpu.py` (fidelity) and `score/cpu_ab.py`
(overhead). Three SDK branches are judged separately from the same runs. A branch passes only if
every gated rule for it holds on each of the two iPhone 17s, with n = 5 runs per scenario per phone.

| Branch | Head | Base | Signal |
| --- | --- | --- | --- |
| dev/instruments-hang-anr | eff84cc1 | dev/instruments-hitches f795ee81 | `device.anr.recovered` for a recovered ANR |
| dev/instruments-main-thread | e056feab | dev/instruments-hang-anr eff84cc1 | `device.profile`, `device.runloop` (AppHang) |
| dev/instruments-device-activity | 3c72395a | main ce5b1300 | `device.activity`, `device.thermal`, `device.power` (Vitals) |

Builds: **treatment** dev/instruments-cpu-eval (eval-main c36a6872 plus the three branches) and,
for overhead only, **base** dev/instruments-cpu-eval-base (eval-main plus dev/instruments-hitches
f795ee81 and the same eval code). Every signal is on by default; neither build sets anything.

## Signals

- **`device.anr.recovered`** (event, scope `io.opentelemetry.apphang`). A hang that reaches the 5 s
  ANR threshold is reported as `device.anr` at the threshold, and, as documented, never also as a
  `device.hang`, so its end was lost. Now, within one watchdog poll of the main thread's recovery,
  a `device.anr.recovered` event carries `device.anr.record_uid` (the ANR's `log.record.uid`) and
  `device.anr.duration` (the whole hang, in seconds), with the ANR's timestamp. Additive: existing
  records are unchanged.
- **`device.profile`** (event, scope `io.opentelemetry.apphang`). While a pass of the main run loop
  is in progress, a sampler on the watchdog queue reads the main thread's run state with
  `thread_info` and walks its stack by frame pointer every 10 ms. The samples build a call tree,
  emitted every 60 s with at least 10 samples, and when the app leaves the foreground. Attributes:
  `period`, `sample_interval`, `running_sample_count`, `blocked_sample_count`, `cpu_time` (the main
  thread's CPU time over the window), `nodes` (`<parent> <image>+0x<offset> <running> <blocked>`,
  heaviest subtrees first, within 8000 bytes), `images` (`<name> <LC_UUID>`), `truncated`.
- **`device.runloop`** (event, same scope). Per 60 s and on leaving the foreground: `pass_count`,
  `busy_time`, `max_pass_duration` and a histogram of pass durations over bounds 8, 16, 33, 100,
  250, 1000 and 5000 ms. A pass runs from the watchdog's `afterWaiting` observer to its
  `beforeWaiting` observer, both at order 0: the definition `device.hang` already uses. Observers
  that run later in `beforeWaiting`, such as Core Animation's commit, count as idle.
- **`device.activity`** (event, scope `io.opentelemetry.vitals`). Every 60 s and on leaving the
  foreground: `system_cpu_utilization` (`host_statistics` CPU ticks, share of all cores),
  `process_cpu_time`, `thread_count`, `running_thread_count`, `threads` (top 8 by CPU in the
  window: `<tid> <s> <name>`), `syscall_count` and `mach_trap_count` (`TASK_EVENTS_INFO`
  `syscalls_unix`, `syscalls_mach`), `context_switch_count`, `fault_count`, `port_count`, plus
  `process.memory.usage` and `device.thermal.state`.
- **`device.thermal`** (`device.thermal.state`) and **`device.power`**
  (`device.power.low_power_mode`, `device.power.battery_state`, `hw.battery.charge`): 5 s after
  start and on every change.

## Truth

All times go on the wall clock through the `sync` signposts, as every other scorer does.

- `anr`: Hangs' `potential-hangs` row covering the injected 6.5 s block.
- `mainthread`: Time Profiler's `time-profile` main-thread samples (1 ms) in the profile's window;
  the app's dSYM symbol table (`--app`) maps profile nodes to the injected functions. Hangs'
  `runloop-events` (`waiting_for_events` intervals of the main run loop, polls with a zero timeout
  left out) for `device.runloop`: busy time is the window minus the waits; a pass ends at each wait.
- `activity`: Activity Monitor's `sysmon-process` (the app's cumulative `sys-calls-unix`,
  `sys-calls-mach`, `context-switch`, `faults`, CPU time, and `thread-count`, `mach-port-count`,
  about 1 Hz, interpolated to the window's ends) and `sysmon-system` (`cpu-total-load`); and the
  injected burn threads, whose CPU time is their spin time. System Load and System Call Trace are
  left out on purpose: on the simulator one 75 s recording left an 8 GB kernel-trace spool that the
  host's DTServiceHub held open, filling the disk and wedging the next recording.
- `thermal`: Thermal State's `device-thermal-state-intervals`; Power Profiler's
  `DeviceChargingState` for `device.power`.

## Scenarios

- `anr` (18 s, `device-common`): one 6.5 s block of the main thread.
- `mainthread` (75 s, `device-mainthread`): 24 main-thread blocks in a seeded order: functions A,
  B and C spin 250, 150 and 100 ms six times each (5 : 3 : 2) and `profileWait` blocks 100 ms on a
  semaphore six times; then run loop phases of 150 × 4 ms every 20 ms, 60 × 12 ms every 50 ms,
  20 × 40 ms every 150 ms and 4 × 300 ms every 800 ms. The script outlasts the first 60 s window.
- `activity` (75 s, `device-activity`): threads `eval.burn.3s` and `eval.burn.1500ms` spin 3 s and
  1.5 s, `eval.syscalls` makes 50 000 `close(-1)` calls, 16 idle threads start; all live to the
  window's end.
- `thermal` (380 s, `device-thermal`, device only): every core busy for 240 s, then 120 s idle.

## Rules (per phone, n = 5 runs of each scenario)

### dev/instruments-hang-anr

1. Every run: exactly one `device.anr` and exactly one `device.anr.recovered` naming it
   (`anr_logged` = 1, `anr_recovered` = 1), and still no `device.hang` overlapping the block by more
   than 1 s (`anr_hang_spans` = 0).
   A run whose block ends less than 3 s before the recording does (a slow launch; the app is
   killed before it can export) is invalid and re-run in place (`anr_invalid_late_block`).
2. The ANR's timestamp within 5 ms of the `potential-hangs` start, and `device.anr.duration` within
   20 ms of its duration, every run (`anr_start_err_ms`, `anr_duration_err_ms`). Simulator pilots
   of the earlier span design, same detector clock: 0.01 to 0.07 ms and −0.03 ms.

### dev/instruments-main-thread

3. `device.profile` is emitted in every run (`profile_emitted`).
4. Shares among A, B and C: |SDK share − Time Profiler share| ≤ 5 pp for each function, p50 over
   the runs, and ≤ 10 pp in every run (`share_err_pp_*`). Pilot: −1.1 to +1.5 pp.
5. Coverage: SDK running samples × 10 ms over Time Profiler's samples in A, B and C, p50 in
   [0.8, 1.2] (`busy_coverage`). Pilot: 0.98.
6. Blocked time: |`profileWait`'s share of the injected functions' samples − 1/6| ≤ 5 pp, p50
   (`wait_share_err_pp`). Time Profiler can't see it; the injection is the truth. Pilot: +0.7 pp.
7. |`cpu_time` / Time Profiler's main-thread time − 1| ≤ 10 %, p50 (`cpu_time_rel_err`). Pilots:
   −1.3 %, −0.8 %, +2.3 %.
8. `device.runloop` is emitted in every run; |pass count error| ≤ 5 %, p50
   (`runloop_pass_rel_err`; pilots 0 %); busy time error in [−15 %, +5 %], p50
   (`runloop_busy_rel_err`; pilots −5.2 %, −6.6 %, −8.5 %, from the definition above); histogram
   counts at 33 ms and up within 2 of truth per bucket in every run (`runloop_bucket{3..7}_abs_err`;
   pilots 0).

### dev/instruments-device-activity

9. `device.activity` is emitted in every run (`activity_emitted`).
10. Counters over the window, |SDK / Activity Monitor − 1| ≤ 5 %, p50: `syscall_count_rel_err`,
    `mach_trap_count_rel_err`, `context_switch_count_rel_err`, `fault_count_rel_err`,
    `process_cpu_time_rel_err`. Activity Monitor reads the same task counters about once a
    second, so the bound covers its sampling at the window's ends.
11. Gauges at the window's end: |thread count error| ≤ 2 and |port count error| ≤ 10, p50
    (`thread_count_abs_err`, `port_count_abs_err`).
12. Burn threads: |listed CPU / injected spin − 1| ≤ 5 % for both, p50
    (`thread_cpu_injected_rel_err_*`). Simulator pilots: 2.998 s and 1.499 s.
13. |`system_cpu_utilization` − Activity Monitor's total load| ≤ 5 pp, p50
    (`system_cpu_err_pp_sysmon`). Simulator pilot against System Load: +2.4 pp.
14. Thermal: every `device.thermal` event names the state Thermal State shows at its time
    (`thermal_agreement` = 1). For each transition Thermal State records, an event within 2 s
    (`thermal_transition_lag_s`). If no run leaves nominal, the transition half is reported
    untested and Thermal State stays partial.
15. Power: `device.power` carries a battery state in every thermal run
    (`power_battery_state_reported`), and plugged in (charging or full) against unplugged agrees
    with `DeviceChargingState` for every event where that table names a state
    (`power_plugged_agreement` = 1).

## Overhead (per phone, `tour-noreplay`, n = 5 base and 5 treatment, interleaved)

Scored by `score/cpu_ab.py --base <base runs> --treatment <treatment runs>`; each gate holds when
the 95 % bootstrap upper bound of median(treatment) − median(base) is within the budget.

16. App CPU ≤ +0.01 cores (`cpu_per_s`).
17. Main-thread share ≤ +0.2 pp (`main_thread_share_pp`).
18. Footprint p50 ≤ +2 MB (`footprint_p50_mb`).
19. No added hangs, missed frames or Instruments hitches (`hangs`, `missed_frames`,
    `instrument_hitches`, budget 0).
20. Payload ≤ 20 KB per minute (`otlp_bytes_per_min`: the whole run's OTLP bytes over the scored
    window, an overstatement). From the fidelity runs, the five events' own attributes at their
    largest, `payload_bytes_per_min_upper` ≤ 20 KB, p50. Pilots: 7.5 to 7.7 KB, of which
    `device.profile` 6.4 to 6.7 KB.

Rules 16 to 20 apply to the three branches together, so a failure there fails each branch until
the A/B is split by branch.

## Expected

Rules 1 to 20 hold. Device-only unknowns: whether `host_statistics`, `TASK_EVENTS_INFO` and
`THREAD_EXTENDED_INFO` read the phone as they read the simulator's host; whether Activity Monitor's
total load is per core (the scorer divides by the cores when any sample passes 100 %); whether
240 s of every core busy moves an iPhone 17 off nominal (REVL-48008's phone stayed nominal in 80 of
80 runs).

## Amendment 1 (after queue row 12, before any run of these builds)

Row 12 ran decf9413 (hang-anr 33bf8adc and main-thread 071e2e9f on hitches d948c2cb) on one
iPhone 17. Fidelity rules 1 to 15 passed. Overhead failed rules 16, 17 and 19, and that verdict
stands for those builds.

- **Cause and fix.** In each of the 5 rounds, treatment used more CPU than base (+0.0011 to +0.0054
  cores) and missed more frames (+3, +1, +1, +1, +1). The profiler suspended the main thread at
  100 Hz in every pass, including the short passes of a smooth tour. It now samples a pass only
  after the pass has run 16 ms, one 60 Hz frame (main-thread e056feab). A pass that long has
  already missed its frame, so a pass that can still make its frame is never suspended.
  `device.profile` is therefore a profile of the main thread's slow work, and
  `device.profile.cpu_time` still counts all of it.
- **Expected fidelity change.** Each injected block loses its first 16 ms of samples. Expected
  values: A, B and C shares +1.8, −0.4 and −1.4 pp; coverage about 0.90; wait share about −1 pp.
  All of these are within the unchanged bars of rules 4 to 6.
- **Overhead analysis (rules 16 to 19).** Runs are paired within each interleaved round, using the
  same `--round` for both arms, and the gate is on the median of the treatment − base differences
  (`score/cpu_ab.py --paired`). Pairing is needed because round 4 of row 12 ran about 35 % lower
  in both arms, and the unpaired bootstrap of medians could not see past it.
  - CPU, main-thread share, footprint and payload: the 95 % bootstrap upper bound of the median
    difference is within budget.
  - Hangs, missed frames and Instruments hitches: the median difference is ≤ 0. An interval on a
    count that is 0 or 1 at random straddles 0 even between two base arms.
  - n = 10 rounds per phone.
  - A third arm runs the base build again in each round (`--aa`). It is reported, not gated.
  - Applied to row 12's runs, this analysis still fails rule 19 (median +1 missed frame) and passes
    rule 16 (+0.0028 cores, 95 % CI [+0.0011, +0.0054]). The amendment does not rescue row 12.
- **Rule 15.** xctrace 16's `DeviceChargingState` has no state column, so `power_plugged_agreement`
  can't be scored. Power Profiler stays partial, with only `power_battery_state_reported` gated.
- **Hitches base.** The base build moves to hitches f795ee81. Rules 1 to 15 carry over from row 12
  for hang-anr and device-activity, whose code is unchanged apart from that rebase. The rebase only
  replayed patches onto f795ee81's observer change. For main-thread, rules 3 to 8 are re-run.

## Amendment 2 (before any run of these builds)

- **One phone.** The lab has one iPhone 17 (Anam's); the second went to another project's evals on
  2026-12-16. Every "per phone" and "on each of the two iPhone 17s" above now means that one phone,
  and a branch passes on it alone. Row 12 already ran there.
- **n = 10 per arm.** Overhead runs 10 rounds of base, treatment and the A/A base arm on that phone.
  Rules 16 to 20 and amendment 1's paired analysis are unchanged.
- **Fidelity.** Rules 1, 2 and 9 to 15 stand from row 12: the hang-anr and device-activity code is
  unchanged apart from the rebase. Main-thread rules 3 to 8 are re-run at n = 10 on e056feab,
  because the 16 ms gate changes what the profiler samples, with their bars unchanged. Amendment 1's
  expected values for the gated profile (coverage about 0.90, shares within 2 pp) sit inside those
  bars, so no rule changes. Simulator pilot of e056feab (2 runs): shares +2.6, −1.2 and −1.3 pp,
  coverage 0.90, wait share −0.6 pp, `cpu_time` −0.7 %, run loop passes exact, busy −6.7 %,
  buckets 0.

## Amendment 3 (after queue row 20, before the added runs)

- **n = 10 for rules 1, 2 and 9 to 15.** Row 12 ran `anr`, `activity` and `thermal` 5 times each on
  decf9413. Five more of each run on the build row 20 used (its app, from 5efce359), and the rules
  are scored once over all 10 runs of each scenario (`score/cpu.py <row 12 runs> <new runs>`). The
  bars are unchanged. A rule on a p50 takes the median of the 10; a rule on every run holds in all
  10. Each half is also reported alone, not gated.
- **Why the two builds pool.** hang-anr 33bf8adc → eff84cc1 and the device-activity branch are the
  same patches (eff84cc1 is a clean replay onto hitches f795ee81). The builds differ in hitches
  f795ee81 and main-thread's 16 ms gate, neither of which touches the ANR, activity or thermal
  code paths.
- Invalid runs (no sync, `anr_invalid_late_block`) are re-run in place, as before.

## Amendment 4 (after queue row 24, before any run of these builds)

Row 24 pooled with row 12 (n = 10) failed rule 10 on `fault_count_rel_err` (p50 +6.36 %, n = 9)
and rule 14 on two runs. That verdict stands for device-activity on those runs. Only changes a
measured mechanism justifies are made; every bar is unchanged.

- **Rule 10: score a window whose ends Activity Monitor can place.** The SDK's first
  `device.activity` window starts at 1.41–1.46 s, inside one Activity Monitor interval (about
  1.12 to 2.15 s) that holds about 3,130 launch page faults, about 130 % of the window's count.
  The scorer interpolates that interval linearly, which puts w0 at 0.27–0.34 of it; the SDK's
  counts place it at 0.25–0.26 in all 9 runs, and the error tracks w0's position (row 24's w0 was
  15–25 ms later, its error larger). Syscalls straddle the same interval with 6 % of their window
  and pass. Faults are flat across the samples at the first window's end in every run
  (results/cpu-v2-faults.md). So the activity scenario starts its work 63 s after the process
  starts (read with `sysctl`, so a late launch or a system alert can't shift it), marks
  `activity-start` and runs inside the second window; the scorer scores the window covering that
  mark, and a run scored on the launch window is invalid and re-run in place
  (`activity_invalid_launch_window`). Without launch the second window holds only about 100 faults,
  too few for a 5 % bound against one-second samples, so a new thread `eval.faults` maps and touches
  five 16 MB anonymous regions (5,120 first-touch faults on 16 KB pages). The recording grows from
  75 s to 140 s. Rules 9 to 13 are scored on that window, bars unchanged. Simulator pilot
  (1 run, no Activity Monitor there): the second window is scored, `fault_count` 5,221, burn
  threads 2.999 s and 1.500 s.
- **Rule 14: a ≥ 3 s tail.** A transition in the recording's last 3 s can't be reported before the
  app is killed (r20's came 40 ms before the end). Such transitions are reported
  (`thermal_transitions_in_tail`) and not scored, and the thermal recording grows from 380 s to
  390 s, so the scripted cooling ends about 25 s before the recording does.
- **Rule 14 agreement: no tolerance.** r17's `nominal` event was stamped 0.15 ms before Thermal
  State's transition. The clocks agree to 0.004 ms (sync spread), and the SDK reads the state only
  after the system changed it, so Thermal State stamps transitions late by an unknown amount. The
  18 transitions don't bound that latency, so `thermal_agreement` stays 1 in every run, as
  preregistered.
- **Runs.** 10 fresh `activity` and 10 fresh `thermal` runs on a treatment build of this commit;
  rules 9 to 15 are scored on those 10 alone. Rules 1 and 2 stand from rows 12 and 24 (n = 10).
- The simulator `activity` recipe drops System Load and System Call Trace (their kernel-trace
  spools wedge the host); the simulator is not the gate.

## Amendment 5 (after queue row 28, before any run under it)

Row 28 (n = 10 on the 9fa45878 build) passed rules 9 to 13 and 15 and failed rule 14's agreement
in 3 of 10 runs (r31, r35, r39). That verdict stands for row 28. Rules 9 to 13 and 15 stand from
it. This is device-activity's last row: if it fails, Thermal State is recorded as partial.

- **Mechanism.** In every one of the 24 scored transitions, the `device.thermal` event named the
  state Thermal State shows next. Event − transition ran from −21.3 ms to +14.4 ms (p50 +2.9 ms),
  with the run clocks agreeing within 0.007 ms (sync spread). The SDK reads
  `ProcessInfo.thermalState` only after the system has changed it, so an event can't precede the
  real change: Thermal State's own stamp is off from it by at least 21 ms. Rule 14's agreement
  half, by matching each event to the interval at its timestamp, tested that stamp, not the SDK.
- **New agreement half of rule 14** (`thermal_sequence_agreement` = 1 in every run): the SDK's
  sequence of states, consecutive repeats removed, equals Thermal State's sequence of states, also
  without repeats. Intervals that end before the SDK's first report (5 s after start) and
  transitions in the 3 s tail (amendment 4) are left out of Thermal State's sequence. It compares
  states in order, not stamps.
- **Lag half, bar unchanged.** For each scored transition, the first event naming the state
  entered, at or after the transition − 1 s, lies within −1 s to +2 s of it
  (`thermal_matching_event_lag_s`); a transition with no such event fails.
- `thermal_agreement` (the old half) is reported, not gated.
- **Runs.** 10 fresh `thermal` runs on the 9fa45878 treatment build, new rounds and seeds; void
  runs re-run in place as before. Row 28's runs rescored under this rule are reference only.
- **If no run leaves nominal,** the transition half is reported untested, as rule 14 already says.
