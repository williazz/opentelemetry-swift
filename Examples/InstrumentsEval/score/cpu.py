#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Scores the CPU, concurrency and energy instrumentations against Instruments.

  python3 score/cpu.py <runs dir>... --out <score dir> [--app <the .app the runs used>]

Writes `cpu-runs.csv`, one row per run and metric, and `cpu-summary.csv`, the p50, its
order-statistic CI, p95, min and max per scenario, metric and phone. The truth for each signal:

- `anr`: `potential-hangs` (Hangs) for the 6.5 s block, against the `device.anr` and the
  `device.anr.recovered` naming it (`device.anr.record_uid`).
- `mainthread`: `time-profile` (Time Profiler) main-thread samples for `device.profile`, and
  `runloop-events` (the run loop intervals the Hangs instrument records) for `device.runloop`.
- `activity`: on a device, `sysmon-process` and `sysmon-system` (Activity Monitor), which read the
  same per-task kernel counters, plus the injected burn threads' CPU; on the simulator, where
  Activity Monitor records nothing, `SystemCPUUsage` and `thread-state` (System Load) and
  `syscall` (System Call Trace). The device recipe leaves those two out: their kernel-trace spools
  run to gigabytes a minute and stay open in the host's DTServiceHub.
- `thermal`: `device-thermal-state-intervals` (Thermal State) for `device.thermal`, and
  `DeviceChargingState` (Power Profiler) for `device.power`.
"""

import argparse
import collections
import csv
import glob
import json
import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import run_data  # noqa: E402
import signals  # noqa: E402
import stats  # noqa: E402
import xctrace_tables as X  # noqa: E402

INJECTED_THREAD_CPU = {"eval.burn.3s": 3.0, "eval.burn.1500ms": 1.5}
PROFILE_FUNCTIONS = {"a": "profileLeafA", "b": "profileLeafB", "c": "profileLeafC", "wait": "profileWait"}
# Mach trap names in System Call Trace's `syscall` table, as opposed to BSD calls, which start `sys_`
# or carry the plain BSD name.
MACH_PREFIXES = ("mach_", "mk_timer", "thread_", "task_", "semaphore_", "swtch", "pid_for_task", "host_")
# The mainthread script's blocks per round: a 250 ms, b 150 ms, c 100 ms and a 100 ms wait.
WAIT_SHARE = 0.10 / 0.60


OWN_PREFIXES = ("device.profile.", "device.runloop.", "device.activity.", "device.thermal.", "device.power.")


def own_bytes(record):
    """JSON bytes of the attributes the event carries itself, not those other processors stamp."""
    own = {k: v for k, v in record["attributes"].items() if k.startswith(OWN_PREFIXES)}
    return float(len(json.dumps(own, separators=(",", ":"))))


def payload(run, scenario):
    """Bytes per minute of the five events, each at most once a minute: the largest of each."""
    out = []
    total = 0.0
    for event in ("device.profile", "device.runloop", "device.activity", "device.thermal", "device.power"):
        records = run.otel_logs(event)
        if records:
            largest = max(own_bytes(r) for r in records)
            total += largest
            out.append((scenario, "bytes_%s" % event, largest))
    out.append((scenario, "payload_bytes_per_min_upper", total))
    return out


def overlap(a0, a1, b0, b1):
    return max(0.0, min(a1, b1) - max(a0, b0))


def app_thread(row, run):
    text = row.text("thread") or ""
    return run.pid is not None and ("pid: %d)" % run.pid) in text


def tid(row):
    element = row.child("thread", "tid")
    return int(element.text) if element is not None and element.text else None


# anr ----------------------------------------------------------------------------------------------

def trace_duration(run):
    """Seconds the recording lasted, from the trace's table of contents, or None."""
    try:
        with open(os.path.join(run.dir, "toc.xml")) as f:
            found = re.search(r"<duration>([0-9.]+)</duration>", f.read())
    except OSError:
        return None
    return float(found.group(1)) if found else None


def score_anr(run):
    """The 6.5 s block against `potential-hangs`: one `device.anr` at its start, one
    `device.anr.recovered` naming it with the block's whole duration, and, as before, no
    `device.hang` for it."""
    out = []
    truth = [t for t in run.truths() if t[2].get("kind") == "anr"]
    hangs = [r for r in run.table("potential-hangs") if app_thread(r, run)] if run.has_table("potential-hangs") else []
    end_of_recording = trace_duration(run)
    for start, duration, _ in truth:
        # The app is killed when the recording ends: a block that ends less than 3 s before then
        # leaves no time to export, and the run is invalid rather than a miss.
        if end_of_recording is not None and start + duration > end_of_recording - 3:
            out.append(("anr", "anr_invalid_late_block", 1.0))
            continue
        apple = [h for h in hangs if overlap(h.num("start") / 1e9, (h.num("start") + h.num("duration")) / 1e9,
                                             start, start + duration) > 0]
        apple = max(apple, key=lambda h: h.num("duration")) if apple else None
        anrs = [a for a in run.otel_logs("device.anr") if start - 1 <= run.t(a["time_ns"]) <= start + duration]
        uids = {a["attributes"].get("log.record.uid") for a in anrs}
        recoveries = [r for r in run.otel_logs("device.anr.recovered")
                      if r["attributes"].get("device.anr.record_uid") in uids]
        hang_spans = [s for s in run.otel_spans("device.hang")
                      if overlap(run.t(s["start_ns"]), run.t(s["end_ns"]), start, start + duration) > 1]
        out.append(("anr", "anr_logged", float(len(anrs))))
        out.append(("anr", "anr_recovered", float(len(recoveries))))
        out.append(("anr", "anr_hang_spans", float(len(hang_spans))))
        if anrs and apple:
            out.append(("anr", "anr_start_err_ms", (run.t(anrs[0]["time_ns"]) - apple.num("start") / 1e9) * 1e3))
        if recoveries and apple:
            out.append(("anr", "anr_duration_err_ms",
                        (recoveries[0]["attributes"]["device.anr.duration"] - apple.num("duration") / 1e9) * 1e3))
    return out


# mainthread: device.profile ---------------------------------------------------------------------

def app_offsets(run, image="HackerNewsDemo"):
    """Offsets into the app binary of every Time Profiler frame, by function name."""
    names = collections.defaultdict(set)
    for path in glob.glob(os.path.join(run.dir, "tables", "time-profile*.xml.gz")):
        for row in X.load(path):
            stack = row.get("stack")
            if stack is None:
                continue
            for frame in stack.iter("frame"):
                frame = X.resolve(frame, row.by_id)
                binary = frame.find("binary")
                binary = X.resolve(binary, row.by_id) if binary is not None else None
                if binary is None or binary.get("name") != image:
                    continue
                address = int(frame.get("addr"), 16)
                load = int(binary.get("load-addr"), 16)
                names[frame.get("name") or "?"].add(address - load)
    return names


def parse_profile(record):
    a = record["attributes"]
    images = [line.split(" ")[0] for line in (a.get("device.profile.images") or "").split("\n") if line]
    nodes = []
    for line in (a.get("device.profile.nodes") or "").split("\n"):
        parent, frame, running, blocked = line.split(" ")
        parent = int(parent)
        if frame == "-":
            image, offset = None, None
        else:
            image_index, offset = frame.split("+0x")
            image = images[int(image_index)] if image_index != "?" else None
            offset = int(offset, 16)
        nodes.append({"parent": parent, "image": image, "offset": offset,
                      "running": int(running), "blocked": int(blocked)})
    return nodes


def symbol_ranges(app, image="HackerNewsDemo"):
    """[(start, end, function)] offsets of the profile functions in the app binary, from its dSYM's
    symbol table, or None without one. Time Profiler only names functions it caught running, so
    it never names `profileWait`, where the main thread is blocked."""
    if not app:
        return None
    for binary in (app + ".dSYM/Contents/Resources/DWARF/" + image, os.path.join(app, image)):
        if os.path.exists(binary):
            break
    else:
        return None
    listing = subprocess.run(["nm", "-n", "--defined-only", binary], capture_output=True, text=True).stdout
    symbols = []
    base = None
    for line in listing.split("\n"):
        parts = line.split(" ", 2)
        if len(parts) != 3:
            continue
        address, kind, name = int(parts[0], 16), parts[1], parts[2]
        if name == "__mh_execute_header":
            base = address
        if kind in ("t", "T"):
            symbols.append((address, name))
    if base is None:
        return None
    ranges = []
    for (address, name), (following, _) in zip(symbols, symbols[1:]):
        for function in PROFILE_FUNCTIONS.values():
            if function in name:
                ranges.append((address - base, following - base, function))
    return ranges or None


def node_functions(nodes, offsets, ranges=None, image="HackerNewsDemo", slack=8):
    """For each node, the set of profile functions on its path from the root: by the dSYM's
    symbol ranges when given, else by the offsets Time Profiler named."""
    lookup = {}
    for name, values in offsets.items():
        for function in PROFILE_FUNCTIONS.values():
            if function in name:
                for value in values:
                    lookup[value] = function
    on_path = []
    for node in nodes:
        functions = set(on_path[node["parent"]]) if node["parent"] >= 0 else set()
        if node["image"] == image and node["offset"] is not None:
            if ranges:
                for start, end, function in ranges:
                    if start <= node["offset"] <= end:
                        functions.add(function)
            else:
                for delta in range(-slack, slack + 1):
                    if node["offset"] + delta in lookup:
                        functions.add(lookup[node["offset"] + delta])
                        break
        on_path.append(functions)
    return on_path


def score_profile(run, ranges=None):
    """Shares of the three injected functions among themselves, SDK against Time Profiler, over the
    profile's window; the share of the injected blocked wait; and the main thread's CPU time."""
    out = []
    profiles = run.otel_logs("device.profile")
    if not profiles:
        out.append(("mainthread", "profile_emitted", 0.0))
        return out
    record = max(profiles, key=lambda p: p["attributes"].get("device.profile.running_sample_count", 0))
    a = record["attributes"]
    w0 = run.t(record["time_ns"])
    w1 = w0 + a["device.profile.period"]
    out.append(("mainthread", "profile_emitted", 1.0))
    out.append(("mainthread", "profile_bytes",
                float(len(a.get("device.profile.nodes", "")) + len(a.get("device.profile.images", "")))))

    nodes = parse_profile(record)
    paths = node_functions(nodes, app_offsets(run), ranges)
    sdk_running = collections.Counter()
    sdk_all = collections.Counter()
    for node, functions in zip(nodes, paths):
        for function in functions:
            sdk_running[function] += node["running"]
            sdk_all[function] += node["running"] + node["blocked"]

    truth = collections.Counter()
    main_weight_s = 0.0
    for row in run.table("time-profile"):
        if not app_thread(row, run) or "Main Thread" not in (row.text("thread") or ""):
            continue
        t = row.num("time") / 1e9
        if not (w0 <= t <= w1):
            continue
        main_weight_s += (row.num("weight") or 1_000_000) / 1e9
        names = X.frames(row.get("stack"), row.by_id)
        for function in PROFILE_FUNCTIONS.values():
            if any(function in name for name in names):
                truth[function] += 1

    leaves = ("profileLeafA", "profileLeafB", "profileLeafC")
    sdk_total = sum(sdk_running[f] for f in leaves)
    truth_total = sum(truth[f] for f in leaves)
    for function in leaves:
        if sdk_total and truth_total:
            out.append(("mainthread", "share_err_pp_%s" % function,
                        (sdk_running[function] / sdk_total - truth[function] / truth_total) * 100))
    if truth_total:
        interval = a["device.profile.sample_interval"]
        out.append(("mainthread", "busy_coverage", sdk_total * interval / (truth_total / 1000.0)))
    injected = sum(sdk_all[f] for f in PROFILE_FUNCTIONS.values())
    if injected:
        out.append(("mainthread", "wait_share_err_pp", (sdk_all["profileWait"] / injected - WAIT_SHARE) * 100))
    if "device.profile.cpu_time" in a and main_weight_s:
        out.append(("mainthread", "cpu_time_rel_err", a["device.profile.cpu_time"] / main_weight_s - 1))
    return out


# mainthread: device.runloop ---------------------------------------------------------------------

def score_runloop(run):
    out = []
    events = run.otel_logs("device.runloop")
    if not events or not run.has_table("runloop-events"):
        out.append(("mainthread", "runloop_emitted", 1.0 if events else 0.0))
        return out
    record = max(events, key=lambda e: e["attributes"]["device.runloop.pass_count"])
    a = record["attributes"]
    w0 = run.t(record["time_ns"])
    w1 = w0 + a["device.runloop.period"]
    starts = {}
    waits = []
    for row in run.table("runloop-events"):
        if row.text("is-main") != "Yes" or not app_thread(row, run):
            continue
        if row.text("interval-type") != "waiting_for_events":
            continue
        key = row.text("interval-identifier")
        t = row.num("timestamp") / 1e9
        if row.text("event-type") == "START":
            # A wait with a zero timeout is a poll: the run loop checks its ports without sleeping,
            # and fires no beforeWaiting or afterWaiting.
            starts[key] = None if row.text("timeout") == "0" else t
        elif key in starts:
            start = starts.pop(key)
            if start is not None:
                waits.append((start, t))
    waits.sort()
    waiting = sum(overlap(s, e, w0, w1) for s, e in waits)
    truth_busy = (w1 - w0) - waiting
    truth_passes = sum(1 for s, e in waits if w0 <= e < w1)
    out.append(("mainthread", "runloop_emitted", 1.0))
    out.append(("mainthread", "runloop_busy_rel_err", a["device.runloop.busy_time"] / truth_busy - 1 if truth_busy else 0))
    out.append(("mainthread", "runloop_pass_rel_err", a["device.runloop.pass_count"] / truth_passes - 1 if truth_passes else 0))
    bounds = a["device.runloop.pass_duration_bounds"]
    truth_buckets = [0] * (len(bounds) + 1)
    for (s0, e0), (s1, _) in zip(waits, waits[1:]):
        if w0 <= e0 < w1:
            duration = s1 - e0
            truth_buckets[next((i for i, b in enumerate(bounds) if duration <= b), len(bounds))] += 1
    for index, (sdk, truth) in enumerate(zip(a["device.runloop.pass_duration_counts"], truth_buckets)):
        if index >= 3:
            out.append(("mainthread", "runloop_bucket%d_abs_err" % index, float(sdk - truth)))
    return out


# activity ---------------------------------------------------------------------------------------

def score_activity(run):
    out = []
    events = run.otel_logs("device.activity")
    if not events:
        out.append(("activity", "activity_emitted", 0.0))
        return out
    marks = ([t for t, m in run.marks() if m == "activity-start"]
             or [t for t, m in run.marks() if m.startswith("scenario=")])
    covering = [e for e in events if marks and run.t(e["time_ns"]) <= marks[0] <= run.t(e["time_ns"]) + e["attributes"]["device.activity.period"]]
    record = covering[0] if covering else events[0]
    a = record["attributes"]
    w0 = run.t(record["time_ns"])
    w1 = w0 + a["device.activity.period"]
    out.append(("activity", "activity_emitted", 1.0))
    # The launch window starts inside launch's page-fault burst, which Activity Monitor's samples
    # can't place: a run scored on it is invalid and re-run in place.
    if record is events[0]:
        out.append(("activity", "activity_invalid_launch_window", 1.0))

    if run.has_table("SystemCPUUsage") and "device.activity.system_cpu_utilization" in a:
        weighted = total = 0.0
        for row in run.table("SystemCPUUsage"):
            s = row.num("start") / 1e9
            e = s + row.num("duration") / 1e9
            o = overlap(s, e, w0, w1)
            if o > 0:
                weighted += o * (row.num("cpu-usage") or 0)
                total += o
        if total:
            out.append(("activity", "system_cpu_err_pp", a["device.activity.system_cpu_utilization"] * 100 - weighted / total))

    if run.has_table("thread-state"):
        cpu_by_tid = collections.Counter()
        for row in run.table("thread-state"):
            if not app_thread(row, run):
                continue
            s = row.num("start") / 1e9
            d = row.num("duration") / 1e9
            cputime = (row.num("cputime") or 0) / 1e9
            if d > 0 and cputime > 0:
                cpu_by_tid[tid(row)] += cputime * overlap(s, s + d, w0, w1) / d
        for line in (a.get("device.activity.threads") or "").split("\n"):
            parts = line.split(" ", 2)
            if len(parts) < 3 or not parts[2].startswith("eval.burn") and parts[2] != "eval.syscalls":
                continue
            truth = cpu_by_tid.get(int(parts[0]))
            if truth:
                out.append(("activity", "thread_cpu_rel_err_%s" % parts[2], float(parts[1]) / truth - 1))

    if run.has_table("syscall") and "device.activity.syscall_count" in a:
        bsd = mach = 0
        for row in run.table("syscall"):
            if app_thread(row, run) and w0 <= row.num("start") / 1e9 < w1:
                if (row.text("call") or "").startswith(MACH_PREFIXES) or "_trap" in (row.text("call") or ""):
                    mach += 1
                else:
                    bsd += 1
        if bsd:
            out.append(("activity", "syscall_rel_err", a["device.activity.syscall_count"] / bsd - 1))
        if mach and "device.activity.mach_trap_count" in a:
            out.append(("activity", "mach_trap_rel_err", a["device.activity.mach_trap_count"] / mach - 1))

    # Injected: each burn thread spins for its named wall time, which on an idle phone's free core
    # is its CPU time.
    for line in (a.get("device.activity.threads") or "").split("\n"):
        parts = line.split(" ", 2)
        if len(parts) == 3 and parts[2] in INJECTED_THREAD_CPU:
            out.append(("activity", "thread_cpu_injected_rel_err_%s" % parts[2],
                        float(parts[1]) / INJECTED_THREAD_CPU[parts[2]] - 1))

    if run.has_table("sysmon-process"):
        out += score_sysmon(run, a, w0, w1)
    return out


def at(samples, t):
    """The value of a cumulative counter at `t`, interpolated between its two nearest samples."""
    before = [(ts, v) for ts, v in samples if ts <= t]
    after = [(ts, v) for ts, v in samples if ts >= t]
    if not before or not after:
        return None
    (t0, v0), (t1, v1) = before[-1], after[0]
    return v0 if t1 == t0 else v0 + (v1 - v0) * (t - t0) / (t1 - t0)


# device.activity attribute -> Activity Monitor (sysmon-process) cumulative counter
SYSMON_COUNTERS = {
    "device.activity.syscall_count": "sys-calls-unix",
    "device.activity.mach_trap_count": "sys-calls-mach",
    "device.activity.context_switch_count": "context-switch",
    "device.activity.fault_count": "faults",
}


def score_sysmon(run, a, w0, w1):
    """`device.activity` against Activity Monitor, which samples the same per-task kernel counters
    about once a second: each counter's change over the event's window, and the gauges at its end."""
    out = []
    rows = sorted((r for r in run.table("sysmon-process") if run.is_app(r)), key=lambda r: r.num("time"))
    if not rows:
        return out
    for attribute, column in SYSMON_COUNTERS.items():
        samples = [(r.num("time") / 1e9, r.num(column)) for r in rows if r.num(column) is not None]
        start, end = at(samples, w0), at(samples, w1)
        if attribute in a and start is not None and end is not None and end > start:
            out.append(("activity", "%s_rel_err" % attribute.split(".")[-1], a[attribute] / (end - start) - 1))
    cpu = [(r.num("time") / 1e9, ((r.num("cpu-total-user") or 0) + (r.num("cpu-total-system") or 0)) / 1e9) for r in rows]
    start, end = at(cpu, w0), at(cpu, w1)
    if "device.activity.process_cpu_time" in a and start is not None and end is not None and end > start:
        out.append(("activity", "process_cpu_time_rel_err", a["device.activity.process_cpu_time"] / (end - start) - 1))
    last = min(rows, key=lambda r: abs(r.num("time") / 1e9 - w1))
    for attribute, column in (("device.activity.thread_count", "thread-count"), ("device.activity.port_count", "mach-port-count")):
        if attribute in a and last.num(column) is not None:
            out.append(("activity", "%s_abs_err" % attribute.split(".")[-1], float(a[attribute] - last.num(column))))
    if run.has_table("sysmon-system") and "device.activity.system_cpu_utilization" in a:
        loads = [r.num("cpu-total-load") for r in run.table("sysmon-system")
                 if r.num("cpu-total-load") is not None and w0 <= r.num("time") / 1e9 <= w1]
        if loads:
            # Activity Monitor's Total Load is per core, up to 100 % times the cores, when any
            # sample passes 100 %; the attribute is a share of all cores.
            if max(r.num("cpu-total-load") or 0 for r in run.table("sysmon-system")) > 100:
                cores = run.info.get("target_cpus") or signals.DEVICE_CORES.get(run.info.get("device_product_type")) or 1
                loads = [load / cores for load in loads]
            out.append(("activity", "system_cpu_err_pp_sysmon",
                        a["device.activity.system_cpu_utilization"] * 100 - sum(loads) / len(loads)))
    return out


# thermal ----------------------------------------------------------------------------------------

THERMAL_TAIL_S = 3


def collapse(states):
    """The states without consecutive repeats."""
    return [state for i, state in enumerate(states) if i == 0 or state != states[i - 1]]


def score_thermal(run):
    out = []
    intervals = []
    for row in run.table("device-thermal-state-intervals"):
        s = row.num("start") / 1e9
        intervals.append((s, s + (row.num("duration") or 0) / 1e9, (row.text("thermal-state") or "").lower()))
    events = run.otel_logs("device.thermal")
    agree = []
    for event in events:
        t = run.t(event["time_ns"])
        truth = [state for s, e, state in intervals if s <= t - 2 <= e or s <= t <= e]
        agree.append(1.0 if event["attributes"].get("device.thermal.state") in truth else 0.0)
    if agree:
        out.append(("thermal", "thermal_agreement", sum(agree) / len(agree)))
    transitions = [s for s, _, _ in intervals[1:]]
    # A transition in the recording's last 3 s (Thermal State's last interval ends with it) has no
    # time left for an event before the app is killed: it is reported, not scored.
    end = max((e for _, e, _ in intervals), default=0)
    out.append(("thermal", "thermal_transitions_in_tail", float(sum(t > end - THERMAL_TAIL_S for t in transitions))))
    transitions = [t for t in transitions if t <= end - THERMAL_TAIL_S]
    for t in transitions:
        lag = [run.t(e["time_ns"]) - t for e in events if run.t(e["time_ns"]) >= t - 1]
        out.append(("thermal", "thermal_transition_lag_s", min(lag) if lag else float("nan")))
    out.append(("thermal", "thermal_transitions_truth", float(len(transitions))))
    # The states in order, compared without Thermal State's stamps: they can be off from the
    # change by more than the SDK's own lag, in either direction.
    # The SDK's first report comes 5 s after start; states that ended before it can't be reported.
    first = min((run.t(e["time_ns"]) for e in events), default=0)
    states = [state for s, e, state in intervals if s <= end - THERMAL_TAIL_S and e >= first]
    reported = [e["attributes"].get("device.thermal.state") for e in sorted(events, key=lambda e: e["time_ns"])]
    out.append(("thermal", "thermal_sequence_agreement", 1.0 if collapse(reported) == collapse(states) else 0.0))
    for t, state in [(s, state) for s, _, state in intervals[1:] if s <= end - THERMAL_TAIL_S]:
        lag = [run.t(e["time_ns"]) - t for e in events
               if e["attributes"].get("device.thermal.state") == state and run.t(e["time_ns"]) >= t - 1]
        out.append(("thermal", "thermal_matching_event_lag_s", min(lag) if lag else float("nan")))
    out += score_power(run)
    return out


def charging_state(row):
    """`unplugged`, `charging` or `full` from a DeviceChargingState row's text, or None."""
    words = " ".join((row.text(column) or "").lower() for column in row if column not in ("start", "duration", "time"))
    if "full" in words or "charged" in words:
        return "full"
    if "not charging" in words or "unplugged" in words or "discharging" in words or "battery" in words:
        return "unplugged"
    if "charging" in words or "plugged" in words or "ac power" in words:
        return "charging"
    return None


def score_power(run):
    """`device.power` battery state against Power Profiler's charging state at the event's time,
    as plugged in (charging or full) or not: at 100 % the two sources may disagree on which."""
    out = []
    events = [e for e in run.otel_logs("device.power") if "device.power.battery_state" in e["attributes"]]
    out.append(("thermal", "power_battery_state_reported", 1.0 if events else 0.0))
    if not events or not run.has_table("DeviceChargingState"):
        return out
    rows = [(r.num("start") / 1e9, (r.num("start") + (r.num("duration") or 0)) / 1e9, charging_state(r))
            for r in run.table("DeviceChargingState") if r.num("start") is not None]
    for event in events:
        t = run.t(event["time_ns"])
        truth = [state for s, e, state in rows if s <= t <= e and state]
        if truth:
            plugged = event["attributes"]["device.power.battery_state"] != "unplugged"
            out.append(("thermal", "power_plugged_agreement", 1.0 if plugged == (truth[0] != "unplugged") else 0.0))
    return out


SYMBOLS = None

SCORERS = {"anr": [score_anr],
           "mainthread": [lambda run: score_profile(run, SYMBOLS), score_runloop, lambda run: payload(run, "mainthread")],
           "activity": [score_activity, lambda run: payload(run, "activity")],
           "thermal": [score_thermal]}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("runs", nargs="+")
    parser.add_argument("--out", required=True)
    parser.add_argument("--app", help="the .app the runs used; its dSYM names the profile functions")
    args = parser.parse_args()
    global SYMBOLS
    SYMBOLS = symbol_ranges(args.app)
    os.makedirs(args.out, exist_ok=True)
    rows = []
    for root in args.runs:
        for directory in sorted(glob.glob(os.path.join(root, "r*-*"))):
            if not os.path.exists(os.path.join(directory, "run.json")):
                continue
            run = run_data.Run(directory)
            scenario = run.info.get("scenario")
            if scenario not in SCORERS or not run.aligned:
                continue
            phone = (run.info.get("udid_sha256") or "")[:8] or "simulator"
            for scorer in SCORERS[scenario]:
                for signal, metric, value in scorer(run):
                    rows.append({"run": run.id, "phone": phone, "scenario": scenario, "metric": metric, "value": value})
    with open(os.path.join(args.out, "cpu-runs.csv"), "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=["run", "phone", "scenario", "metric", "value"])
        writer.writeheader()
        writer.writerows(rows)
    groups = collections.defaultdict(list)
    for row in rows:
        groups[(row["scenario"], row["metric"], row["phone"])].append(row["value"])
    with open(os.path.join(args.out, "cpu-summary.csv"), "w", newline="") as f:
        writer = csv.writer(f)
        writer.writerow(["scenario", "metric", "phone", "n", "p50", "ci_low", "ci_high", "p95", "min", "max"])
        for (scenario, metric, phone), values in sorted(groups.items()):
            values = [v for v in values if v == v]
            if not values:
                continue
            summary = stats.summary(values)
            writer.writerow([scenario, metric, phone, len(values)] + [summary.get(k) for k in ("p50", "ci_low", "ci_high", "p95", "min", "max")])
            print("%-10s %-38s %-10s n=%-3d p50=%s" % (scenario, metric, phone, len(values), summary.get("p50")))


if __name__ == "__main__":
    main()
