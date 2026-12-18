# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Scores each OTel signal of one run against the xctrace table that sees the same thing.

Every scorer returns (pairs, metrics). A pair is one ground-truth event and the OTel event matched
to it, or either side alone (a miss or a false positive). A metric is one number for the run.
Times are seconds on the trace's time base; errors are OTel minus truth, in milliseconds.
"""

import json
import re
import statistics
from datetime import datetime

import xctrace_tables as X

# Logical cores by product type, for device runs whose run.json has no target_cpus (mac/run.py).
DEVICE_CORES = {"iPhone17,2": 6, "iPhone18,3": 6}

SDK_PATTERNS = [
    ("SessionReplay", r"SessionReplay|Replay[A-Z]|SwiftUIDisplayList|RenderBox|Wireframe"),
    ("AppHang", r"AppHang|HangDetector|HangWatchdog|JitterRecorder|BusyWindow|RunLoopObserver|UpdateLinkMonitor|UpdateSequence|JankWindow|JankRecorder"),
    ("Vitals", r"Vitals|CPUReading|MemoryReader|BatteryReader"),
    ("Screen", r"ScreenInstrumentation|ScreenSpanProcessor|ScreenLogRecordProcessor|otelScreen|ScreenStack|FirstDraw|NavigationTracker"),
    ("AppLaunch", r"Mincore|AppLaunch|LaunchPageSampling|AppStart"),
    ("Crash", r"KSCrash|kscrash|CrashInstrumentation"),
    ("URLSession", r"URLSessionInstrumentation|URLSessionLogger|NetworkStatus"),
    ("Sessions", r"SessionManager|SessionSpanProcessor|SessionLogRecordProcessor|SessionEvent"),
    ("Users", r"UserSpanProcessor|UserLogRecordProcessor|UserManager"),
    ("SignPost", r"SignPostIntegration|os_signpost"),
    ("Export", r"Otlp|OTLP|SwiftProtobuf|Protobuf|BatchSpanProcessor|BatchLogRecordProcessor|HTTPClient"),
    ("SDK core", r"OpenTelemetry|SpanSdk|RecordEventsReadableSpan|SpanBuilderSdk|LoggerSdk|LogRecordBuilderSdk|AttributesDictionary"),
]


def pair(run, signal, **fields):
    row = {"run_id": run.id, "scenario": run.info["scenario"], "round": run.info["round"],
           "seq": run.info["seq"], "arm": run.info.get("arm"), "measured": run.info.get("measured", 1),
           "signal": signal}
    row.update(fields)
    return row


def metric(run, signal, name, value, unit, **fields):
    return pair(run, signal, metric=name, value=value, unit=unit, **fields)


def ms(seconds):
    return None if seconds is None else round(seconds * 1000, 3)


def match_intervals(truth, otel, min_overlap=0.0):
    """Greedy one-to-one matching of (start, end, payload) intervals by overlap."""
    candidates = []
    for i, (ts, te, _) in enumerate(truth):
        for j, (os_, oe, _) in enumerate(otel):
            overlap = min(te, oe) - max(ts, os_)
            if overlap > min_overlap:
                candidates.append((-overlap, i, j))
    candidates.sort()
    used_t, used_o, matches = set(), set(), []
    for _, i, j in candidates:
        if i in used_t or j in used_o:
            continue
        used_t.add(i)
        used_o.add(j)
        matches.append((i, j))
    misses = [i for i in range(len(truth)) if i not in used_t]
    extras = [j for j in range(len(otel)) if j not in used_o]
    return matches, misses, extras


# Hangs -----------------------------------------------------------------------------------------

def hangs(run):
    pairs, metrics = [], []
    if not run.aligned:
        return pairs, metrics
    window_start, window_end = run.window()
    xs = []
    for r in run.table("potential-hangs"):
        if not run.is_app(r):
            continue
        start, duration = r.num("start") / 1e9, r.num("duration") / 1e9
        xs.append((start, start + duration, r.text("hang-type")))
    before = [x for x in xs if x[1] <= window_start]
    xs = [x for x in xs if x[1] > window_start]
    os_ = []
    for s in run.otel_spans("device.hang"):
        start, end = run.t(s["start_ns"]), run.t(s["end_ns"])
        os_.append((start, end, s))
    matches, misses, extras = match_intervals(xs, os_)
    truths = [t for t in run.truths() if t[2].get("kind") in ("hang", "anr")]
    for i, j in matches:
        x, o = xs[i], os_[j]
        stack = o[2]["attributes"].get("exception.stacktrace") or ""
        injected = next((t for t in truths if t[0] <= x[0] + 0.05 and x[0] <= t[0] + t[1]), None)
        pairs.append(pair(run, "hang", outcome="TP", x_start_s=x[0], x_dur_ms=ms(x[1] - x[0]), x_type=x[2],
                          o_start_s=o[0], o_dur_ms=ms(o[1] - o[0]), start_err_ms=ms(o[0] - x[0]),
                          end_err_ms=ms(o[1] - x[1]), dur_err_ms=ms((o[1] - o[0]) - (x[1] - x[0])),
                          injected_ms=injected[2].get("ms") if injected else None,
                          stack_has_injected_frame=bool(re.search(r"blockMainThread|InstrumentsEvalScenario.*spin", stack)) if injected else None,
                          stack_frames=stack.count("\n") + 1 if stack else 0))
    for i in misses:
        x = xs[i]
        injected = next((t for t in truths if t[0] <= x[0] + 0.05 and x[0] <= t[0] + t[1]), None)
        pairs.append(pair(run, "hang", outcome="FN", x_start_s=x[0], x_dur_ms=ms(x[1] - x[0]), x_type=x[2],
                          injected_ms=injected[2].get("ms") if injected else None))
    for j in extras:
        o = os_[j]
        pairs.append(pair(run, "hang", outcome="FP", o_start_s=o[0], o_dur_ms=ms(o[1] - o[0])))
    # Detection against the injected blocks, for both tools, by designed duration.
    for t in truths:
        if t[2].get("kind") != "hang":
            continue
        start, end = t[0], t[0] + t[1]
        x_hit = any(x[0] < end and start < x[1] for x in xs)
        o_hit = any(o[0] < end and start < o[1] for o in os_)
        pairs.append(pair(run, "hang-injected", injected_ms=int(t[2]["ms"]), truth_dur_ms=ms(t[1]),
                          x_detected=x_hit, o_detected=o_hit))
    metrics.append(metric(run, "hang", "xctrace_hangs_before_window", len(before), "count"))
    return pairs, metrics


def anr(run):
    pairs, metrics = [], []
    if not run.aligned:
        return pairs, metrics
    truths = [t for t in run.truths() if t[2].get("kind") == "anr"]
    anrs = run.otel_logs("device.anr")
    xs = [(r.num("start") / 1e9, r.num("duration") / 1e9) for r in run.table("potential-hangs") if run.is_app(r)]
    for t in truths:
        x = next((h for h in xs if h[0] < t[0] + t[1] and t[0] < h[0] + h[1]), None)
        o = next((l for l in anrs if t[0] - 1 <= run.t(l["observed_ns"] or l["time_ns"]) <= t[0] + t[1] + 1), None)
        hang_span = next((s for s in run.otel_spans("device.hang")
                          if run.t(s["start_ns"]) < t[0] + t[1] and t[0] < run.t(s["end_ns"])), None)
        pairs.append(pair(run, "anr", truth_start_s=t[0], truth_dur_ms=ms(t[1]),
                          x_start_s=x[0] if x else None, x_dur_ms=ms(x[1]) if x else None,
                          o_detected=o is not None,
                          o_time_err_ms=ms(run.t(o["time_ns"]) - x[0]) if o and x else None,
                          o_latency_ms=ms(run.t(o["observed_ns"]) - x[0]) if o and x and o["observed_ns"] else None,
                          o_hang_span=hang_span is not None,
                          o_hang_dur_err_ms=ms(run.t(hang_span["end_ns"]) - run.t(hang_span["start_ns"]) - x[1]) if hang_span and x else None))
    return pairs, metrics


# Frames and jitter -----------------------------------------------------------------------------

def app_updates(run):
    """Starts of UIKit's per-frame update sequences in the app: one per frame the app commits."""
    starts = sorted({r.num("start") for r in run.intervals()
                     if r.text("name") == "UpdateSequence" and r.text("subsystem") == "com.apple.UIKit"})
    return [s / 1e9 for s in starts]


def frame_period(updates):
    gaps = [b - a for a, b in zip(updates, updates[1:]) if b - a > 0.004]
    return statistics.median(gaps) if gaps else 1 / 60


def hitches_in(updates, period, start, end):
    """Count gaps over 1.5 periods and missed frames, or report missing evidence without a gap."""
    inside = [u for u in updates if start <= u < end]
    if len(inside) < 2:
        return None, None
    count, missed = 0, 0
    for a, b in zip(inside, inside[1:]):
        gap = b - a
        if gap > 1.5 * period:
            count += 1
            missed += round(gap / period) - 1
    return count, missed


def main_thread_busy(run, start, end):
    """Seconds of CPU the app's main thread used in [start, end), from Time Profiler samples."""
    total = 0.0
    for r in run.table("time-profile"):
        t = r.num("time") / 1e9
        if not (start <= t < end) or not run.is_app(r, "process") and not run.is_app(r, "thread"):
            continue
        thread = r.text("thread") or ""
        if "Main Thread" in thread or "main" in thread.lower().split(" ")[0:1]:
            total += (r.num("weight") or 1_000_000) / 1e9
    return total


def jitter(run):
    pairs, metrics = [], []
    if not run.aligned:
        return pairs, metrics
    updates = app_updates(run)
    period = frame_period(updates)
    events = [(run.t(l["time_ns"]), l) for l in run.otel_logs("device.jitter")]
    phases = [t for t in run.truths() if t[2].get("kind") == "jitter"]
    windows = [(t[0], t[0] + t[1], "busy_ms=%s interval_ms=%s" % (t[2]["busy_ms"], t[2]["interval_ms"]),
                int(t[2]["busy_ms"]) / int(t[2]["interval_ms"])) for t in phases]
    # Control windows: the 2 s before each phase, after the previous phase's tail.
    for t in phases:
        windows.append((t[0] - 2.2, t[0] - 0.2, "control", 0.0))
    device_hitches = instrument_hitches(run)
    fps = fps_estimates(run)
    for start, end, label, designed in windows:
        hitch_count, missed = hitches_in(updates, period, start, end)
        busy = main_thread_busy(run, start, end)
        inside = [e for e in events if start <= e[0] < end + 0.2]
        o_busy = [e[1]["attributes"].get("device.jitter.busy_time") for e in inside]
        device = {}
        if device_hitches is not None:
            hit = [h for h in device_hitches if start <= h[0] < end]
            device.update(x_instrument_hitches=len(hit), x_instrument_hitch_ms=ms(sum(h[1] for h in hit)))
        if fps is not None:
            seen = [f for s_, e_, f in fps if s_ < end and start < e_]
            device.update(x_fps_min=min(seen) if seen else None)
        pairs.append(pair(run, "jitter", window=label, designed_busy_rate=designed, window_s=round(end - start, 3),
                          frame_period_ms=ms(period), x_hitches=hitch_count, x_missed_frames=missed,
                          x_main_busy_rate=round(busy / (end - start), 4),
                          o_events=len(inside), o_busy_time_p50=statistics.median(o_busy) if o_busy else None, **device))
    return pairs, metrics


def instrument_hitches(run):
    """The Hitches instrument's hitches in the app (device only): [(start_s, duration_s)], or None
    when the recording has no Hitches table."""
    if not run.has_table("hitches"):
        return None
    return sorted((r.num("start") / 1e9, (r.num("duration") or 0) / 1e9) for r in run.table("hitches") if run.is_app(r))


def fps_estimates(run):
    """Core Animation FPS's per-interval estimates (device only): [(start_s, end_s, fps)], or None."""
    if not run.has_table("core-animation-fps-estimate"):
        return None
    out = []
    for r in run.table("core-animation-fps-estimate"):
        start, period, fps = r.num("interval"), r.num("period") or 0, r.num("fps")
        if start is not None and fps is not None:
            out.append((start / 1e9, (start + period) / 1e9, fps))
    return out


# Network ---------------------------------------------------------------------------------------

def network(run):
    pairs, metrics = [], []
    served = {e["i"]: e for e in run.server if e.get("kind") == "bytes"}
    spans = [s for s in run.spans if s["scope"] == "NSURLSession" or s["name"].startswith("HTTP ")]
    by_index = {}
    for s in spans:
        url = s["attributes"].get("http.url") or s["attributes"].get("url.full") or ""
        m = re.search(r"[?&]i=([^&]+)", url)
        key = m.group(1) if m else ("refused" if "refused" in url else url)
        by_index[key] = s
    if run.info["app_scenario"] != "network":
        metrics.append(metric(run, "http", "spans", len(spans), "count"))
        return pairs, metrics
    for key, e in served.items():
        if key == "timeout":
            continue
        s = by_index.pop(key, None)
        row = dict(key=key, server_status=e["status"], server_bytes=e["n"], delay_ms=e["delay_ms"],
                   server_received_ns=e["received_ns"], server_sent_ns=e["sent_ns"])
        if s is None:
            pairs.append(pair(run, "http", outcome="FN", **row))
            continue
        attrs = s["attributes"]
        status = attrs.get("http.status_code") or attrs.get("http.response.status_code")
        size = attrs.get("http.response.body.size") or attrs.get("http.response_content_length")
        pairs.append(pair(run, "http", outcome="TP", **row,
                          o_status=status, status_match=status == e["status"],
                          o_bytes=size, bytes_match=(size == e["n"]) if size is not None else None,
                          start_lead_ms=ms((e["received_ns"] - s["start_ns"]) / 1e9),
                          end_lag_ms=ms((s["end_ns"] - e["sent_ns"]) / 1e9),
                          o_dur_ms=ms((s["end_ns"] - s["start_ns"]) / 1e9),
                          server_dur_ms=ms((e["sent_ns"] - e["received_ns"]) / 1e9),
                          error_type=attrs.get("error.type"), status_code=s["status"].get("code")))
    for key in ("refused", "timeout"):
        s = by_index.pop(key, None)
        pairs.append(pair(run, "http-failure", key=key, o_span=s is not None,
                          o_error=(s["status"].get("code") in (2, "STATUS_CODE_ERROR") or bool(s["attributes"].get("error.type"))) if s else None,
                          o_error_type=s["attributes"].get("error.type") if s else None,
                          o_dur_ms=ms((s["end_ns"] - s["start_ns"]) / 1e9) if s else None))
    for key, s in by_index.items():
        pairs.append(pair(run, "http", outcome="FP", key=key, o_dur_ms=ms((s["end_ns"] - s["start_ns"]) / 1e9)))
    p, m = http_traffic(run, spans)
    return pairs + p, metrics + m


def http_traffic(run, spans):
    """Spans against the HTTP Traffic instrument's URLSession task intervals, which only a device
    fills; a recording with no app task leaves this signal out."""
    tasks = {}
    for r in run.table("com-apple-cfnetwork-task-intervals"):
        url = r.text("url") or ""
        if not run.is_app(r) or "/eval/" not in url:
            continue
        m = re.search(r"[?&]i=([^&]+)", url)
        tasks[m.group(1) if m else ("refused" if "refused" in url else url)] = r
    pairs, metrics = [], []
    connections = [r for r in run.table("NetworkConnectionStats") if run.is_app(r)]
    if run.has_table("NetworkConnectionStats"):
        metrics.append(metric(run, "http-traffic", "network_connections", len(connections), "count"))
    if not tasks or not run.aligned:
        return pairs, metrics
    by_key = {}
    for s in spans:
        url = s["attributes"].get("http.url") or s["attributes"].get("url.full") or ""
        m = re.search(r"[?&]i=([^&]+)", url)
        by_key[m.group(1) if m else ("refused" if "refused" in url else url)] = s
    for key, r in tasks.items():
        start = r.num("start") / 1e9
        duration = (r.num("duration") or 0) / 1e9
        row = dict(key=key, x_start_s=round(start, 6), x_dur_ms=ms(duration), x_successful=r.text("successful"),
                   x_error_code=r.text("error-code"))
        s = by_key.pop(key, None)
        if s is None:
            pairs.append(pair(run, "http-traffic", outcome="FN", **row))
            continue
        o_start, o_end = run.t(s["start_ns"]), run.t(s["end_ns"])
        pairs.append(pair(run, "http-traffic", outcome="TP", **row, o_dur_ms=ms(o_end - o_start),
                          start_err_ms=ms(o_start - start), end_err_ms=ms(o_end - (start + duration)),
                          dur_err_ms=ms((o_end - o_start) - duration),
                          o_error=s["status"].get("code") in (2, "STATUS_CODE_ERROR") or bool(s["attributes"].get("error.type"))))
    for key, s in by_key.items():
        pairs.append(pair(run, "http-traffic", outcome="FP", key=key, o_dur_ms=ms((s["end_ns"] - s["start_ns"]) / 1e9)))
    return pairs, metrics


# OTLP retries ----------------------------------------------------------------------------------

def retries(run):
    pairs, metrics = [], []
    if run.info["scenario"] != "retry":
        return pairs, metrics
    batches = {}
    for e in run.server:
        if e.get("kind") == "otlp":
            batches.setdefault(e["digest"], []).append(e)
    for digest, attempts in batches.items():
        attempts.sort(key=lambda e: e["received_ns"])
        batch = attempts[0]["batch"]
        mode = "503x2" if batch % 2 == 0 else "429+Retry-After:2"
        expected = 3 if batch % 2 == 0 else 2
        gaps = [(b["received_ns"] - a["sent_ns"]) / 1e9 for a, b in zip(attempts, attempts[1:])]
        if mode == "503x2":
            bounds = [(0.8, 1.2 + 0.05), (1.2, 1.8 + 0.05)]
        else:
            bounds = [(2.0, 2.0 * 1.2 + 0.05)]
        in_bounds = [lo <= g <= hi for g, (lo, hi) in zip(gaps, bounds)]
        pairs.append(pair(run, "otlp-retry", path=attempts[0]["path"], batch=batch, mode=mode,
                          attempts=len(attempts), expected_attempts=expected,
                          delivered=attempts[-1]["status"] == 200,
                          gap1_s=round(gaps[0], 4) if gaps else None, gap2_s=round(gaps[1], 4) if len(gaps) > 1 else None,
                          gaps_in_policy=all(in_bounds) and len(gaps) == expected - 1))
    expected_spans = 30
    got = len(run.otel_spans("eval.retry"))
    metrics.append(metric(run, "otlp-retry", "spans_delivered", got, "count", expected=expected_spans))
    self_telemetry = [s for s in run.spans if re.search(r"export|retry|otlp", s["name"], re.I) and not s["name"].startswith("eval.")] + \
        [l for l in run.logs if re.search(r"export|retry|otlp", l["event_name"] or "", re.I)]
    metrics.append(metric(run, "otlp-retry", "self_telemetry_records", len(self_telemetry), "count"))
    return pairs, metrics


# CPU and memory --------------------------------------------------------------------------------

def cpu(run):
    pairs, metrics = [], []
    if run.info["app_scenario"] != "cpu" or not run.aligned:
        return pairs, metrics
    cores = (run.info.get("target_cpus") or DEVICE_CORES.get(run.info.get("device_product_type"))
             or (run.info.get("host_cpus") if run.info.get("target") != "device" else None) or 1)
    samples = []
    for r in run.table("time-profile"):
        if run.is_app(r, "process") or run.is_app(r, "thread"):
            samples.append((r.num("time") / 1e9, (r.num("weight") or 1_000_000) / 1e9))
    samples.sort()
    phases = [t for t in run.truths() if t[2].get("kind") == "cpu"]
    for s in run.otel_spans("eval.tick"):
        a = s["attributes"]
        used, available = a.get("process.cpu.used_time"), a.get("process.cpu.available_time")
        if used is None or not available:
            continue
        t = run.t(s["start_ns"])
        phase = next((p for p in phases if p[0] + 1.5 <= t <= p[0] + p[1]), None)
        if phase is None:
            continue
        window = available / cores
        truth = sum(w for (st, w) in samples if t - window <= st < t)
        best = min((abs(sum(w for (st, w) in samples if end - window <= st < end) - used), end)
                   for end in [t - k * 0.05 for k in range(0, 21)])
        pairs.append(pair(run, "cpu", threads=int(phase[2]["threads"]), t_s=t, window_s=round(window, 4),
                          o_cores=round(used / window, 4), x_cores=round(truth / window, 4),
                          err_cores=round((used - truth) / window, 4),
                          o_utilization=a.get("process.cpu.utilization"),
                          best_lag_ms=round((t - best[1]) * 1000, 1)))
    return pairs, metrics


def memory(run):
    pairs, metrics = [], []
    if run.info["app_scenario"] != "memory":
        return pairs, metrics
    samples = [(f["before_ns"] + f["after_ns"]) / 2 for f in run.footprint if f.get("bytes")]
    values = [f["bytes"] for f in run.footprint if f.get("bytes")]
    steps = [t for t in run.truths() if t[2].get("kind") == "memory"] if run.aligned else []
    for s in run.otel_spans("eval.tick"):
        o = s["attributes"].get("process.memory.usage")
        if o is None or not samples:
            continue
        k = min(range(len(samples)), key=lambda i: abs(samples[i] - s["start_ns"]))
        dt = abs(samples[k] - s["start_ns"]) / 1e9
        if dt > 0.3:
            continue
        step = None
        if run.aligned:
            t = run.t(s["start_ns"])
            step = next((p for p in steps if p[0] + 1.2 <= t <= p[0] + p[1]), None)
        pairs.append(pair(run, "memory", step=(step[2].get("step") + ("-" + step[2]["mb"] if "mb" in step[2] else "")) if step else None,
                          steady=step is not None, o_mb=round(o / 2**20, 2), x_mb=round(values[k] / 2**20, 2),
                          err_mb=round((o - values[k]) / 2**20, 2), err_rel=round((o - values[k]) / values[k], 4),
                          sample_dt_ms=round(dt * 1000, 1)))
    warnings = [r for r in run.table("os-log") if re.search(r"memory warning|didReceiveMemoryWarning|lowmem", r.text("message") or "", re.I)]
    otel_warnings = [l for l in run.logs if re.search(r"memory|pressure|warning", l["event_name"] or "", re.I)]
    metrics.append(metric(run, "memory-warning", "xctrace_os_log_rows", len(warnings), "count"))
    metrics.append(metric(run, "memory-warning", "otel_records", len(otel_warnings), "count"))
    return pairs, metrics


# Signposts -------------------------------------------------------------------------------------

def signposts(run):
    pairs, metrics = [], []
    if not run.aligned:
        return pairs, metrics
    xs = [r for r in run.intervals() if r.text("subsystem") == "OpenTelemetry" and r.text("name") == "Span"]
    xs = sorted({(r.num("start"), r.num("duration"), r.text("start-message")) for r in xs})
    used = set()
    duration = (run.info["record_ended_ns"] - run.info["record_started_ns"]) / 1e9
    spans = [s for s in run.spans if 0 < run.t(s["end_ns"]) < duration]
    lifetimes = [(s["start_ns"], s["end_ns"], s["span_id"]) for s in spans]

    def overlaps(span):
        return any(a < span["end_ns"] and span["start_ns"] < b and i != span["span_id"] for a, b, i in lifetimes)
    # Matched on the end, which SignPostIntegration records when the span ends; its begin is when
    # the span object was started, which differs from a span's own start time when that is set.
    unmatched = []
    for s in spans:
        start, end = run.t(s["start_ns"]), run.t(s["end_ns"])
        candidates = [(abs((x[0] + x[1]) / 1e9 - end), k) for k, x in enumerate(xs) if x[2] == s["name"] and k not in used]
        candidates = [c for c in candidates if c[0] < 0.5]
        if not candidates:
            unmatched.append(s)
            continue
        _, k = min(candidates)
        used.add(k)
        x = xs[k]
        xs_start, xs_end = x[0] / 1e9, (x[0] + x[1]) / 1e9
        pairs.append(pair(run, "signpost", outcome="TP", name=s["name"],
                          concurrent=overlaps(s),
                          backdated=backdated(s),
                          start_err_ms=ms(start - xs_start), end_err_ms=ms(end - xs_end),
                          dur_err_ms=ms((end - start) - (xs_end - xs_start)), o_dur_ms=ms(end - start)))
    # A span given both an explicit start and end (app.start.pre_init) is written when it is created,
    # long after its own end; pair what is left by name, in order.
    for s in unmatched:
        start, end = run.t(s["start_ns"]), run.t(s["end_ns"])
        left = [k for k, x in enumerate(xs) if x[2] == s["name"] and k not in used]
        if not left:
            pairs.append(pair(run, "signpost", outcome="FN", name=s["name"], o_dur_ms=ms(end - start)))
            continue
        k = left[0]
        used.add(k)
        xs_start, xs_end = xs[k][0] / 1e9, (xs[k][0] + xs[k][1]) / 1e9
        pairs.append(pair(run, "signpost", outcome="TP", name=s["name"], concurrent=overlaps(s), backdated=True, retimed=True,
                          start_err_ms=ms(start - xs_start), end_err_ms=ms(end - xs_end),
                          dur_err_ms=ms((end - start) - (xs_end - xs_start)), o_dur_ms=ms(end - start)))
    for k, x in enumerate(xs):
        if k not in used:
            pairs.append(pair(run, "signpost", outcome="FP", name=x[2], x_dur_ms=ms(x[1] / 1e9)))
    return pairs, metrics


def backdated(span):
    """Spans whose instrumentation sets an explicit start time (inventory: start_timestamp)."""
    return (span["scope"] == "io.opentelemetry.lifecycle" or span["name"].startswith("app.screen.time_to_first_draw")
            or span["name"] == "device.hang")


# Launch and resume -----------------------------------------------------------------------------

def _launch_measurements(run, name):
    """Begin (SpringBoard) and End (app) of Apple's launch measurement signposts, in seconds."""
    begins, ends = [], []
    for r in run.signposts():
        if r.text("subsystem") != "com.apple.app_launch_measurement" or r.text("name") != name:
            continue
        kind = r.text("event-type")
        t = r.num("time") / 1e9
        if kind == "Begin":
            begins.append(t)
        elif kind == "End" and run.is_app(r):
            ends.append(t)
    begins = sorted(set(begins))
    ends = sorted(set(ends))
    out = []
    for end in ends:
        before = [b for b in begins if b <= end]
        if before:
            out.append((before[-1], end))
    return out


def _first_frame_end(run):
    """The app's first ApplicationFirstFramePresentation End, for a launch whose SpringBoard Begin
    came before the recording started, or None."""
    ends = [r.num("time") / 1e9 for r in run.signposts()
            if r.text("subsystem") == "com.apple.app_launch_measurement"
            and r.text("name") == "ApplicationFirstFramePresentation" and r.text("event-type") == "End" and run.is_app(r)]
    return min(ends) if ends else None


def _lifecycle_launch(run):
    """The App Launch instrument's launch (device only): from the app's first Initializing period to the
    end of Initial Frame Rendering, with the period names joined, or None."""
    rows = sorted((r.num("start"), r.num("duration") or 0, r.text("period") or "") for r in run.table("life-cycle-period")
                  if run.is_app(r) and r.num("start") is not None)
    first = next((i for i, r in enumerate(rows) if r[2].startswith("Initializing")), None)
    if first is None:
        return None
    rendered = next((r for r in rows[first:] if r[2] == "Launching - Initial Frame Rendering"), None)
    if rendered is None:
        return None
    periods = [r[2] for r in rows[first:] if r[0] <= rendered[0]]
    return rows[first][0] / 1e9, (rendered[0] + rendered[1]) / 1e9, ";".join(periods)


VM_DISK_READ = "File Backed Page In"
VM_CACHE_HIT = "Page Cache Hit"
VM_COLD_RATIO = 0.5


def _vm_launch_type(run, until_s):
    """Apple's launch type from the virtual-memory table, the way Scripts/compare-app-launch-accuracy.py
    reads it: `warm` when most __TEXT pages the app touched before its first frame were page cache
    hits before its first file-backed page-in. Needs run.json's text_segments; None without them."""
    segments = run.info.get("text_segments") or []
    if not segments or not run.has_table("virtual-memory"):
        return None
    page_size = run.info.get("page_size") or 16384
    page = lambda address: address - address % page_size
    headers = {start for start, _, _ in segments}
    events = []
    for r in run.table("virtual-memory"):
        start, address = r.num("start"), r.num("address")
        if start is None or address is None or not run.is_app(r) or start / 1e9 >= until_s:
            continue
        if any(lo <= address < lo + size for lo, size, _ in segments) and page(address) not in headers:
            events.append((start, r.text("operation") or "", address))
    events.sort()
    reads = [e for e in events if e[1] == VM_DISK_READ]
    first_read = reads[0][0] if reads else float("inf")
    touched = {page(e[2]) for e in events}
    pre_cached = {page(e[2]) for e in events if e[1] == VM_CACHE_HIT and e[0] < first_read}
    return dict(vm_type="warm" if len(pre_cached) >= VM_COLD_RATIO * max(len(touched), 1) else "cold",
                vm_touched_pages=len(touched), vm_pre_cached_pages=len(pre_cached),
                vm_disk_read_pages=len({page(e[2]) for e in reads}))


def launch(run):
    pairs, metrics = [], []
    if run.info["app_scenario"] not in ("launch", "bgfg") or not run.aligned:
        return pairs, metrics
    x = _launch_measurements(run, "ApplicationFirstFramePresentation")
    spans = [s for s in run.otel_spans("app.start") if run.t(s["end_ns"]) > 0]
    expected_type = {"launch-cold": "cold", "launch-warm": "warm", "launch-cold-vm": "cold", "launch-purge-vm": "cold",
                     "launch-over-vm": "cold", "launch-warm-vm": "warm", "launch-cold-applaunch": "cold",
                     "launch-warm-applaunch": "warm"}.get(run.info["scenario"])
    lifecycle = _lifecycle_launch(run)
    first_frame_end = _first_frame_end(run) if not x else None
    vm_until = x[0][1] if x else (first_frame_end or (lifecycle[1] if lifecycle else None))
    vm = _vm_launch_type(run, vm_until) if vm_until is not None else None
    label_type = expected_type
    if vm:
        expected_type = vm["vm_type"]
    if x and spans:
        (xb, xe), s = x[0], spans[0]
        o_start, o_end = run.t(s["start_ns"]), run.t(s["end_ns"])
        pairs.append(pair(run, "launch", outcome="TP", x_dur_ms=ms(xe - xb), o_dur_ms=ms(o_end - o_start),
                          dur_err_ms=ms((o_end - o_start) - (xe - xb)), start_err_ms=ms(o_start - xb),
                          end_err_ms=ms(o_end - xe), o_type=s["attributes"].get("app.start.type"),
                          expected_type=expected_type,
                          o_outcome=s["attributes"].get("app.start.outcome"),
                          o_page_in_ratio=s["attributes"].get("app.start.pages.text.page_in_ratio"),
                          **(dict(label_type=label_type, **vm) if vm else {})))
    elif x:
        pairs.append(pair(run, "launch", outcome="FN", x_dur_ms=ms(x[0][1] - x[0][0])))
    elif first_frame_end is not None and spans:
        s = spans[0]
        pairs.append(pair(run, "launch", outcome="TP", end_err_ms=ms(run.t(s["end_ns"]) - first_frame_end),
                          o_type=s["attributes"].get("app.start.type"), expected_type=expected_type,
                          o_outcome=s["attributes"].get("app.start.outcome"),
                          o_page_in_ratio=s["attributes"].get("app.start.pages.text.page_in_ratio"),
                          x_note="launch began before the recording",
                          **(dict(label_type=label_type, **vm) if vm else {})))
    if spans and not x and first_frame_end is None and not lifecycle:
        pairs.append(pair(run, "launch", outcome="FP"))
    if lifecycle:
        (xb, xe, periods) = lifecycle
        row = dict(x_dur_ms=ms(xe - xb), expected_type=expected_type, x_periods=periods,
                   **(dict(label_type=label_type, **vm) if vm else {}))
        if spans:
            s = spans[0]
            o_start, o_end = run.t(s["start_ns"]), run.t(s["end_ns"])
            pairs.append(pair(run, "launch-lifecycle", outcome="TP", **row, o_dur_ms=ms(o_end - o_start),
                              dur_err_ms=ms((o_end - o_start) - (xe - xb)), start_err_ms=ms(o_start - xb),
                              end_err_ms=ms(o_end - xe), o_type=s["attributes"].get("app.start.type"),
                              o_page_in_ratio=s["attributes"].get("app.start.pages.text.page_in_ratio")))
        else:
            pairs.append(pair(run, "launch-lifecycle", outcome="FN", **row))
    if run.info["app_scenario"] == "bgfg":
        xr = _launch_measurements(run, "ApplicationActivationFirstFramePresentation")
        xr = [i for i in xr if not x or i[1] > x[0][1] + 0.5]
        resumes = [(run.t(s["start_ns"]), run.t(s["end_ns"]), s) for s in run.otel_spans("app.resume")]
        matches, misses, extras = match_intervals([(b, e, None) for b, e in xr], resumes, min_overlap=-0.5)
        for i, j in matches:
            (xb, xe), (ob, oe, s) = xr[i], resumes[j]
            pairs.append(pair(run, "resume", outcome="TP", x_dur_ms=ms(xe - xb), o_dur_ms=ms(oe - ob),
                              dur_err_ms=ms((oe - ob) - (xe - xb)), start_err_ms=ms(ob - xb), end_err_ms=ms(oe - xe),
                              o_type=s["attributes"].get("app.resume.type"),
                              o_background_s=s["attributes"].get("app.resume.background.duration")))
        for i in misses:
            pairs.append(pair(run, "resume", outcome="FN", x_dur_ms=ms(xr[i][1] - xr[i][0])))
        for j in extras:
            pairs.append(pair(run, "resume", outcome="FP", o_dur_ms=ms(resumes[j][1] - resumes[j][0])))
        for action in run.info.get("actions", []):
            if action["action"] != "background":
                continue
            t0 = action["returned_ns"]
            near = sorted({s["name"] for s in run.spans if t0 - 0.5e9 <= s["start_ns"] <= t0 + 1.5e9 and not s["name"].startswith("eval.")} |
                          {l["event_name"] or "log" for l in run.logs if t0 - 0.5e9 <= l["time_ns"] <= t0 + 1.5e9})
            pairs.append(pair(run, "background", otel_records_near=";".join(near),
                              otel_background_event=any(re.search(r"background|session\.end", n) for n in near)))
    return pairs, metrics


# Navigation and first draw ---------------------------------------------------------------------

def navigation(run):
    pairs, metrics = [], []
    if run.info["app_scenario"] != "nav" or not run.aligned:
        return pairs, metrics
    steps = [(t, int(m.split("=")[1])) for t, m in run.marks() if m.startswith("nav step=")]
    commits = sorted({(r.num("start") / 1e9, (r.num("start") + r.num("duration")) / 1e9)
                      for r in run.intervals() if r.text("subsystem") == "com.apple.coreanimation" and r.text("name") == "Commit"
                      and run.is_app(r, "process") or (r.text("subsystem") == "com.apple.coreanimation" and r.text("name") == "Commit" and r.text("process") is None)})
    ttfd = sorted(((run.t(s["start_ns"]), run.t(s["end_ns"]), s) for s in run.otel_spans("app.screen.time_to_first_draw")), key=lambda x: x[0])
    navs = sorted(((run.t(l["time_ns"]), l) for l in run.otel_logs("app.navigation.complete")), key=lambda x: x[0])
    for k, (t, index) in enumerate(steps):
        next_t = steps[k + 1][0] if k + 1 < len(steps) else t + 1.5
        first_commit = next((c for c in commits if c[0] >= t), None)
        span = next((x for x in ttfd if t - 0.01 <= x[0] < next_t), None)
        nav = [n for n in navs if t - 0.01 <= n[0] < next_t]
        row = dict(step=index, x_commit_end_ms=ms(first_commit[1] - t) if first_commit else None,
                   o_nav_events=len(nav), o_nav_type=nav[0][1]["attributes"].get("app.navigation.type") if nav else None,
                   o_screen=nav[0][1]["attributes"].get("app.screen.name") if nav else None,
                   o_nav_lag_ms=ms(nav[0][0] - t) if nav else None)
        if span:
            row.update(o_ttfd_ms=ms(span[1] - span[0]), o_ttfd_end_ms=ms(span[1] - t),
                       ttfd_end_err_ms=ms(span[1] - first_commit[1]) if first_commit else None,
                       screen=span[2]["attributes"].get("app.screen.name"))
        pairs.append(pair(run, "navigation", **row))
    return pairs, metrics


# Crash -----------------------------------------------------------------------------------------

def parse_ips(path):
    text = open(path).read()
    header, _, body = text.partition("\n")
    try:
        return json.loads(header), json.loads(body)
    except json.JSONDecodeError:
        return json.loads(header), {}


def kscrash_top_app_offset(report):
    """Image offset of the first app frame in the crashed thread of an Apple-format KSCrash report."""
    lines = report.split("\n")
    crashed = [i for i, line in enumerate(lines) if re.match(r"Thread \d+ Crashed:", line)]
    for line in lines[crashed[0] + 1:] if crashed else []:
        if not line.strip():
            break
        match = re.match(r"\d+\s+HackerNewsDemo\s+0x[0-9a-f]+ 0x[0-9a-f]+ \+ (\d+)", line)
        if match:
            return int(match.group(1))
    return None


def crash(run):
    pairs, metrics = [], []
    crashes = run.otel_logs("device.crash")
    if run.info["scenario"] != "crash":
        metrics.append(metric(run, "crash", "false_positive_crashes", len(crashes), "count",
                              note="KSCrash report of the previous run's termination"))
        return pairs, metrics
    import os
    ips_path = os.path.join(run.dir, "crash.ips")
    after = run.info.get("after_window_ns") or [0, 1 << 62]
    reported = [l for l in crashes if l["observed_ns"] >= after[0] or l["time_ns"] >= run.info["record_started_ns"]]
    reported = [l for l in reported if l["time_ns"] >= run.info["record_started_ns"]]
    if not os.path.exists(ips_path):
        pairs.append(pair(run, "crash", outcome="no-ips", crash_type=run.info.get("crash_type"), o_reported=len(reported)))
        return pairs, metrics
    header, body = parse_ips(ips_path)
    capture = body.get("captureTime")
    capture_ns = None
    if capture:
        capture_ns = int(datetime.strptime(capture, "%Y-%m-%d %H:%M:%S.%f %z").timestamp() * 1e9)
    exception = body.get("exception", {})
    threads = body.get("threads", [])
    faulting = body.get("faultingThread")
    frames = threads[faulting].get("frames", []) if faulting is not None and faulting < len(threads) else []
    images = body.get("usedImages", [])
    app_offsets = [f.get("imageOffset") for f in frames if f.get("imageIndex") is not None and f["imageIndex"] < len(images)
                   and "HackerNewsDemo" in (images[f["imageIndex"]].get("name") or "")]
    app_frames = [f.get("symbol") for f in frames if f.get("imageIndex") is not None and f["imageIndex"] < len(images)
                  and "HackerNewsDemo" in (images[f["imageIndex"]].get("name") or "") and f.get("symbol")]
    real = [l for l in reported if l["attributes"].get("exception.type") != "termination"]
    o = min(real, key=lambda l: abs(l["time_ns"] - (capture_ns or l["time_ns"]))) if real else None
    stack = ((o["attributes"].get("exception.stacktrace") or "") + (o["attributes"].get("exception.message") or "")) if o else ""
    top = app_frames[0] if app_frames else None
    top_parts = [part for part in top.split("(")[0].strip().split(" ")[-1].split(".") if part] if top else []
    pairs.append(pair(run, "crash", outcome="TP" if o else "FN", crash_type=run.info.get("crash_type"),
                      ips_exception=exception.get("type"), ips_signal=exception.get("signal"),
                      o_exception_type=o["attributes"].get("exception.type") if o else None,
                      time_err_ms=ms((o["time_ns"] - capture_ns) / 1e9) if o and capture_ns else None,
                      ips_top_app_frame=top,
                      o_stack_has_top_app_frame=all(part in stack for part in top_parts) if (o and top_parts) else None,
                      o_top_app_offset_match=(kscrash_top_app_offset(stack) == app_offsets[0]) if (o and app_offsets) else None,
                      o_stack_symbolicated=("CrashType" in (o["attributes"].get("exception.stacktrace") or "")) if o else None,
                      o_reports=len(reported), o_termination_reports=len(reported) - len(real)))
    return pairs, metrics


# Resource and environment ----------------------------------------------------------------------

def resource(run, toc_text):
    pairs, metrics = [], []
    resources = [s["resource"] for s in run.spans[:1]] + [l["resource"] for l in run.logs[:1]]
    if not resources:
        return pairs, metrics
    r = resources[0]
    xpid = None
    for row in run.table("process-info"):
        if (row.text("process-name") or "").startswith("HackerNewsDemo"):
            xpid = row.num("pid")
    os_version = re.search(r'os-version="([^"]+)"', toc_text)
    model = re.search(r'<device [^>]*model="([^"]+)"', toc_text)
    metrics.append(metric(run, "resource", "pid_match", int(xpid == r.get("process.pid")) if xpid else None, "bool"))
    metrics.append(metric(run, "resource", "os_version_match",
                          int(bool(os_version) and re.sub(r"(\.0)+$", "", str(r.get("os.version", ""))) == re.sub(r"(\.0)+$", "", os_version.group(1).split(" ")[0])), "bool",
                          o=r.get("os.version"), x=os_version.group(1) if os_version else None))
    metrics.append(metric(run, "resource", "device_model", None, "text", o=r.get("device.model.identifier"),
                          x=model.group(1) if model else None))
    return pairs, metrics


def thermal(run):
    states = sorted({r.text("thermal-state") for r in run.table("device-thermal-state-intervals")})
    return [], [metric(run, "thermal", "xctrace_states", "|".join(s for s in states if s), "text")]


# Overhead --------------------------------------------------------------------------------------

def sdk_module(stack):
    for name in stack:
        for module, pattern in SDK_PATTERNS:
            if re.search(pattern, name):
                return module
    return None


def overhead(run):
    pairs, metrics = [], []
    if run.info["app_scenario"] != "tour" or not run.aligned:
        return pairs, metrics
    start, end = run.window()
    cpu_s, main_s = 0.0, 0.0
    by_module = {}
    for r in run.table("time-profile"):
        t = r.num("time") / 1e9
        if not (start <= t < end) or not (run.is_app(r, "process") or run.is_app(r, "thread")):
            continue
        weight = (r.num("weight") or 1_000_000) / 1e9
        cpu_s += weight
        if "Main Thread" in (r.text("thread") or ""):
            main_s += weight
        module = sdk_module(X.frames(r.get("stack"), r.by_id))
        if module:
            by_module[module] = by_module.get(module, 0) + weight
    updates = app_updates(run)
    period = frame_period(updates)
    hitch_count, missed = hitches_in(updates, period, start, end)
    hangs = [r for r in run.table("potential-hangs") if run.is_app(r) and start <= r.num("start") / 1e9 < end]
    footprints = sorted(f["bytes"] for f in run.footprint if f.get("bytes"))
    duration = end - start
    metrics += [
        metric(run, "overhead", "cpu_s", round(cpu_s, 4), "s", window_s=round(duration, 3)),
        metric(run, "overhead", "cpu_per_s", round(cpu_s / duration, 5), "s/s"),
        metric(run, "overhead", "main_thread_cpu_s", round(main_s, 4), "s"),
        metric(run, "overhead", "sdk_cpu_s", round(sum(by_module.values()), 4), "s"),
        metric(run, "overhead", "hitches", hitch_count, "count"),
        metric(run, "overhead", "missed_frames", missed, "count"),
        metric(run, "overhead", "hangs", len(hangs), "count"),
        metric(run, "overhead", "footprint_p50_mb", round(statistics.median(footprints) / 2**20, 2) if footprints else None, "MB"),
        metric(run, "overhead", "footprint_max_mb", round(footprints[-1] / 2**20, 2) if footprints else None, "MB"),
        metric(run, "overhead", "otlp_bytes", sum(e["bytes"] for e in run.server if e.get("kind") == "otlp"), "B"),
    ]
    for module, seconds in sorted(by_module.items()):
        metrics.append(metric(run, "overhead", "sdk_cpu_s:" + module, round(seconds, 4), "s"))
    device_hitches = instrument_hitches(run)
    if device_hitches is not None:
        inside = [h for h in device_hitches if start <= h[0] < end]
        metrics += [metric(run, "overhead", "instrument_hitches", len(inside), "count"),
                    metric(run, "overhead", "instrument_hitch_ms", ms(sum(h[1] for h in inside)), "ms")]
    if run.has_table("ProcessSubsystemPowerImpact"):
        impact = {}
        # Row kinds 1 and 2 re-aggregate the same time; kind 0 holds the per-interval impacts.
        for r in run.table("ProcessSubsystemPowerImpact"):
            if not run.is_app(r) or r.text("row-kind") != "0":
                continue
            t, duration = r.num("start"), r.num("duration") or 0
            if t is None or not (start <= t / 1e9 < end):
                continue
            for column in ("cpu-impact", "display-impact", "gpu-impact", "networking-impact"):
                value = r.num(column)
                if value is not None:
                    impact[column] = impact.get(column, 0.0) + value * duration / 1e9
        for column, value in sorted(impact.items()):
            metrics.append(metric(run, "overhead", "power_" + column.replace("-", "_") + "_s", round(value, 4), "impact*s"))
    return pairs, metrics


# app.jank ----------------------------------------------------------------------------------------

def gap_hitches(updates, period, start, end):
    """[(update_s, hitch_s, missed)] for every gap over 1.5 periods between updates in [start, end)."""
    inside = [u for u in updates if start <= u < end]
    if len(inside) < 2:
        raise ValueError("insufficient UIKit update timestamps for jank window")
    out = []
    for a, b in zip(inside, inside[1:]):
        if b - a > 1.5 * period:
            out.append((b, b - a - period, round((b - a) / period) - 1))
    return out


def vsync_period(run):
    """Median display vsync interval from the Display instrument, or None."""
    if not run.has_table("display-vsyncs-interval"):
        return None
    durations = sorted(r.num("duration") / 1e9 for r in run.table("display-vsyncs-interval")
                       if r.num("duration") and 0.002 < r.num("duration") / 1e9 < 0.05)
    return statistics.median(durations) if durations else None


def mean_fps(fps, start, end):
    """Time-weighted mean of Core Animation FPS estimates over [start, end), or None."""
    total, weight = 0.0, 0.0
    for s_, e_, f in fps or []:
        overlap = min(e_, end) - max(s_, start)
        if overlap > 0:
            total += f * overlap
            weight += overlap
    return round(total / weight, 2) if weight else None


def is_app_commit(run, row):
    """Core Animation Commits nests the process in the thread: "Main Thread (0x1) (App, pid: 42)"."""
    return run.is_app(row) or (run.pid is not None and "pid: %d)" % run.pid in (row.text("thread") or ""))


def counted_misses(updates, period, start, end):
    """Refreshes in [start, end) with no update: the window's refreshes minus its updates. Assumes the
    app wanted a frame at every refresh, as the scenario's animation does."""
    return max(0, round((end - start) / period) - len([u for u in updates if start <= u < end]))


def jank(run):
    """app.jank against UIKit's update sequence (hitches, frame rate), Core Animation Commits
    (commit time), Display (refresh rate) and, on a device, Core Animation FPS."""
    pairs, metrics = [], []
    phases = [t for t in run.truths() if t[2].get("kind") == "jank"]
    if not run.aligned or not phases:
        return pairs, metrics
    updates = app_updates(run)
    period = frame_period(updates)
    vsync = vsync_period(run)
    fps = fps_estimates(run)
    commits = [(r.num("start") / 1e9, (r.num("duration") or 0) / 1e9)
               for r in run.table("coreanimation-commit-interval") if is_app_commit(run, r) and r.num("start") is not None]
    events = []
    for l in run.otel_logs("app.jank"):
        a = l["attributes"]
        end = run.t(l["time_ns"])
        events.append((end - (a.get("app.jank.period") or 5), end, a))
    windows = [(t[0], t[0] + t[1], t[2].get("phase")) for t in phases]
    windows += [(t[0] - 2.2, t[0] - 0.2, "control") for t in phases]
    for start, end, label in windows:
        truth = gap_hitches(updates, period, start, end + 0.3)
        inside = [e for e in events if start - 0.05 <= e[0] < end]
        slow = [e for e in inside if (e[2].get("app.jank.threshold") or 0) < 0.7]
        row = dict(window=label, window_s=round(end - start, 3), frame_period_ms=ms(period),
                   x_hitches=len(truth), x_missed_frames=sum(h[2] for h in truth),
                   x_hitch_ms=ms(sum(h[1] for h in truth)),
                   x_counted_misses=counted_misses(updates, period, start, end),
                   o_events=len(inside),
                   o_frames=sum(e[2].get("app.jank.frame_count") or 0 for e in inside),
                   o_missed_frames=sum(e[2].get("ios.jank.missed_frame_count") or 0 for e in slow),
                   o_hitch_ms=ms(sum(e[2].get("ios.jank.hitch_time") or 0 for e in slow)),
                   o_commit_hitches=sum(e[2].get("ios.jank.commit_hitch_count") or 0 for e in slow))
        if slow:
            ws, we, a = slow[0]
            x_updates = len([u for u in updates if ws <= u < we])
            row.update(
                jank_window_s=round(we - ws, 3),
                x_fps=round(x_updates / (we - ws), 2), o_fps=round((a.get("ios.ui_update.count") or 0) / (we - ws), 2),
                x_device_fps=mean_fps(fps, ws, we),
                x_commit_ms=ms(sum(d for s_, d in commits if ws <= s_ < we)),
                o_commit_ms=ms(a.get("ios.ui_update.commit_time")),
                x_commits=len([1 for s_, d in commits if ws <= s_ < we]),
                x_refresh_hz=round(1 / vsync, 1) if vsync else round(1 / period, 1),
                x_refresh_source="display" if vsync else "updates",
                o_refresh_hz=a.get("ios.display.refresh_rate"),
                o_threshold_ms=ms(a.get("app.jank.threshold")))
        pairs.append(pair(run, "jank", **row))
    return pairs, metrics


SCORERS = [hangs, anr, jitter, jank, network, retries, cpu, memory, signposts, launch, navigation, crash, thermal, overhead]
