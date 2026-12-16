#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Charts and numbers.json from a score dir.

  report/make_report.py <score dir> <out dir> [--measured 1]
"""
import csv, json, os, sys, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "score"))
import charts, stats
from charts import BLUE, ORANGE, SKY, VERM

score, out = sys.argv[1], sys.argv[2]
measured = sys.argv[sys.argv.index("--measured") + 1] if "--measured" in sys.argv else "1"
os.makedirs(os.path.join(out, "charts"), exist_ok=True)
read = lambda f: list(csv.DictReader(open(os.path.join(score, f))))
runs = {r["run_id"]: r for r in read("runs.csv")}
ok = {k for k, r in runs.items() if r.get("measured") == measured and r.get("ok") == "1"}
pairs = [p for p in read("pairs.csv") if p["run_id"] in ok]
metrics = [m for m in read("metrics.csv") if m["run_id"] in ok]
num = lambda v: float(v) if v not in (None, "", "None") else None
N = {}


def col(signal, column, **where):
    vals = []
    for p in pairs:
        if p["signal"] != signal or any(p.get(k) != v for k, v in where.items()):
            continue
        v = num(p.get(column))
        if v is not None:
            vals.append(v)
    return vals


def put(key, values):
    s = stats.summary(values)
    N[key] = {k: (round(v, 4) if isinstance(v, float) else v) for k, v in s.items()}
    return values

C = os.path.join(out, "charts")
# Hangs
rows = [(lab, put("hang." + c, col("hang", c, outcome="TP", scenario="hang")), BLUE, "o")
        for lab, c in (("start error", "start_err_ms"), ("end error", "end_err_ms"), ("duration error", "dur_err_ms"))]
charts.strip(f"{C}/hang-timing.svg", "device.hang minus Instruments potential-hangs (ms)",
             "Timing error of each matched hang in the hang scenario.", "ms", rows, digits=2)
det = collections.defaultdict(lambda: [0, 0, 0, 0])
for p in pairs:
    if p["signal"] == "hang-injected":
        d = det[int(float(p["injected_ms"]))]
        d[0] += p["x_detected"] == "True"; d[1] += p["o_detected"] == "True"; d[2] += 1
brows = []
for ms in sorted(det):
    x, o, n, _ = det[ms]
    for tool, k, color in (("Instruments", x, ORANGE), ("OTel", o, BLUE)):
        lo, hi = stats.wilson(k, n)
        brows.append((f"{ms} ms block, {tool}", k / n, lo, hi, color))
        N[f"hang.detect.{ms}.{tool}"] = {"k": k, "n": n, "lo": lo, "hi": hi}
charts.bars(f"{C}/hang-detection.svg", "Share of injected main-thread blocks reported as hangs",
            "Detection rate per injected block duration for Instruments (orange) and device.hang (blue); whiskers are 95 % Wilson intervals.", "share", brows)
# ANR
put("anr.latency", col("anr", "o_latency_ms")); put("anr.time_err", col("anr", "o_time_err_ms"))
N["anr.hang_span"] = collections.Counter(p.get("o_hang_span") for p in pairs if p["signal"] == "anr")
N["anr.detected"] = collections.Counter(p.get("o_detected") for p in pairs if p["signal"] == "anr")
# HTTP
rows = [("span start before server receive", put("http.start_lead", col("http", "start_lead_ms", outcome="TP")), BLUE, "o"),
        ("span end after server send", put("http.end_lag", col("http", "end_lag_ms", outcome="TP")), BLUE, "o")]
charts.strip(f"{C}/http-timing.svg", "HTTP span edges against the server log (ms)", "Lead of span start and lag of span end per request.", "ms", rows, clip=(0, 40), digits=2)
N["http.outcomes"] = collections.Counter(p.get("outcome") for p in pairs if p["signal"] == "http")
N["http.status_match"] = collections.Counter(p.get("status_match") for p in pairs if p["signal"] == "http" and p.get("outcome") == "TP")
N["http.bytes_match"] = collections.Counter(p.get("bytes_match") for p in pairs if p["signal"] == "http" and p.get("outcome") == "TP")
N["http.failure"] = collections.Counter((p.get("key"), p.get("o_span"), p.get("o_error")) for p in pairs if p["signal"] == "http-failure")
# Signposts
def kind(p):
    if p.get("retimed") == "True":
        return "explicit start and end"
    return "explicit start" if p.get("backdated") == "True" else ("concurrent" if p.get("concurrent") == "True" else "sequential")
rows = []
for k in ("sequential", "concurrent", "explicit start"):
    for lab, c in (("start", "start_err_ms"), ("end", "end_err_ms"), ("duration", "dur_err_ms")):
        vals = [num(p[c]) for p in pairs if p["signal"] == "signpost" and p.get("outcome") == "TP" and kind(p) == k and num(p.get(c)) is not None]
        rows.append((f"{k} span, {lab} error", put(f"signpost.{k}.{c}", vals), {"sequential": BLUE, "explicit start": ORANGE, "concurrent": VERM}[k], "o" if k == "sequential" else "s"))
charts.strip(f"{C}/signpost-timing.svg", "SignPostIntegration interval minus the OTel span (ms)", "Error of each Points of Interest interval against its span, by span kind.", "ms", rows, clip=(-400, 400), digits=2)
put("signpost.retimed.dur_err_ms", [num(p["dur_err_ms"]) for p in pairs if p["signal"] == "signpost" and p.get("retimed") == "True"])
N["signpost.by_name"] = {f"{n}|{k}": stats.summary([num(p["dur_err_ms"]) for p in pairs if p["signal"] == "signpost" and p.get("outcome") == "TP" and p["name"] == n and kind(p) == k]).get("p50") for n, k in {(p["name"], kind(p)) for p in pairs if p["signal"] == "signpost" and p.get("outcome") == "TP"}}
N["signpost.outcomes"] = collections.Counter((kind(p), p.get("outcome")) for p in pairs if p["signal"] == "signpost")
N["signpost.fn_names"] = collections.Counter(p.get("name") for p in pairs if p["signal"] == "signpost" and p.get("outcome") == "FN").most_common(8)
N["signpost.fp_names"] = collections.Counter(p.get("name") for p in pairs if p["signal"] == "signpost" and p.get("outcome") == "FP").most_common(8)
# Launch and resume
rows = []
for sc in ("launch-cold", "launch-warm", "bgfg"):
    for lab, c in (("start", "start_err_ms"), ("end", "end_err_ms"), ("duration", "dur_err_ms")):
        rows.append((f"app.start {sc}, {lab}", put(f"launch.{sc}.{c}", col("launch", c, scenario=sc, outcome="TP")), BLUE, "o"))
for lab, c in (("start", "start_err_ms"), ("end", "end_err_ms"), ("duration", "dur_err_ms")):
    rows.append((f"app.resume, {lab}", put(f"resume.{c}", col("resume", c, outcome="TP")), ORANGE, "s"))
charts.strip(f"{C}/launch-timing.svg", "app.start and app.resume minus Apple's app_launch_measurement (ms)", "Timing error of launch and resume spans against SpringBoard's launch measurement signposts.", "ms", rows, clip=(-100, 600), digits=1)
for sc in ("launch-cold", "launch-warm", "bgfg"):
    put(f"launch.{sc}.x_dur", col("launch", "x_dur_ms", scenario=sc, outcome="TP"))
    put(f"launch.{sc}.o_dur", col("launch", "o_dur_ms", scenario=sc, outcome="TP"))
put("resume.x_dur", col("resume", "x_dur_ms", outcome="TP")); put("resume.o_dur", col("resume", "o_dur_ms", outcome="TP"))
N["launch.type"] = collections.Counter((p["scenario"], p.get("expected_type"), p.get("o_type")) for p in pairs if p["signal"] == "launch")
N["launch.outcomes"] = collections.Counter((p["scenario"], p.get("outcome")) for p in pairs if p["signal"] == "launch")
N["resume.outcomes"] = collections.Counter(p.get("outcome") for p in pairs if p["signal"] == "resume")
N["background"] = collections.Counter(p.get("otel_background_event") for p in pairs if p["signal"] == "background")
# Navigation
rows = [("time_to_first_draw end vs first commit", put("nav.ttfd_end", col("navigation", "ttfd_end_err_ms")), BLUE, "o"),
        ] + [(f"navigation event after a {t}", put(f"nav.lag.{t}", col("navigation", "o_nav_lag_ms", o_nav_type=t)), ORANGE, "s")
             for t in ("push", "replace", "reset", "modal", "pop", "pop_to", "dismiss")]
put("nav.lag", col("navigation", "o_nav_lag_ms"))
charts.strip(f"{C}/navigation.svg", "Screen instrumentation against Core Animation commits (ms)", "First-draw end error and navigation event lag per scripted step.", "ms", rows, clip=(0, 600))
N["nav.events"] = collections.Counter(p.get("o_nav_events") for p in pairs if p["signal"] == "navigation")
N["nav.by_type"] = {t: stats.summary(col("navigation", "o_nav_lag_ms", o_nav_type=t)).get("p50") for t in {p.get("o_nav_type") for p in pairs if p["signal"] == "navigation"}}
N["nav.by_screen"] = {t: stats.summary(col("navigation", "o_nav_lag_ms", screen=t)).get("p50") for t in {p.get("screen") for p in pairs if p["signal"] == "navigation"}}
# Jitter
jit = collections.defaultdict(list)
for p in pairs:
    if p["signal"] == "jitter":
        jit[p["window"]].append(p)
N["jitter"] = {w: {"designed": ps[0]["designed_busy_rate"], "x_busy": stats.summary([num(p["x_main_busy_rate"]) for p in ps]).get("p50"),
                   "x_hitches": stats.summary([num(p["x_hitches"]) for p in ps]).get("p50"),
                   "x_missed": stats.summary([num(p["x_missed_frames"]) for p in ps]).get("p50"),
                   "o_events_runs": sum(num(p["o_events"]) > 0 for p in ps), "runs": len(ps)} for w, ps in jit.items()}
# CPU
rows = [(f"{t} busy threads", put(f"cpu.{t}", col("cpu", "err_cores", threads=t)), BLUE, "o") for t in ("0", "1", "2", "4")]
charts.strip(f"{C}/cpu.svg", "Vitals CPU minus Time Profiler CPU, same window (cores)", "Error of process.cpu.used_time over its window against Time Profiler samples, per designed load.", "cores", rows, digits=3)
for t in ("0", "1", "2", "4"):
    put(f"cpu.lag.{t}", col("cpu", "best_lag_ms", threads=t))
# Memory
steps = sorted({p.get("step") for p in pairs if p["signal"] == "memory" and p.get("steady") == "True"})
rows = [(f"{s}", put(f"memory.{s}", col("memory", "err_mb", step=s, steady="True")), BLUE, "o") for s in steps]
charts.strip(f"{C}/memory.svg", "process.memory.usage minus footprint, steady phases (MB)", "Error of each memory reading against the nearest footprint sample.", "MB", rows, digits=2)
put("memory.transition", col("memory", "err_mb", steady="False"))
# Crash
N["crash"] = [{k: p.get(k) for k in ("run_id", "crash_type", "outcome", "ips_exception", "o_exception_type", "time_err_ms", "ips_top_app_frame", "o_top_app_offset_match", "o_stack_symbolicated", "o_termination_reports")} for p in pairs if p["signal"] == "crash"]
# Retries
for mode in ("503x2", "429+Retry-After:2"):
    put(f"retry.{mode}.gap1", col("otlp-retry", "gap1_s", mode=mode)); put(f"retry.{mode}.gap2", col("otlp-retry", "gap2_s", mode=mode))
N["retry.attempts"] = collections.Counter((p.get("mode"), p.get("attempts"), p.get("expected_attempts"), p.get("delivered"), p.get("gaps_in_policy")) for p in pairs if p["signal"] == "otlp-retry")
# Metrics
mm = collections.defaultdict(list)
for m in metrics:
    mm[(m["signal"], m["metric"], m["arm"] if m["signal"] == "overhead" else m["scenario"])].append(m["value"])
N["metrics"] = {"|".join(k): collections.Counter(v).most_common(6) for k, v in mm.items() if k[0] != "overhead"}
ov = {}
for (sig, met, arm), vals in mm.items():
    if sig == "overhead":
        ov.setdefault(met, {})[arm] = [float(v) for v in vals if v not in ("", None)]
rows = []
for met, lab in (("cpu_per_s", "app CPU (cores)"), ("main_thread_cpu_s", "main-thread CPU (s per run)"), ("footprint_p50_mb", "footprint p50 (MB)"), ("hitches", "hitches per run"), ("otlp_bytes", "OTLP bytes per run")):
    for arm in ("on", "noreplay", "off"):
        vals = ov.get(met, {}).get(arm, [])
        put(f"overhead.{met}.{arm}", vals)
for met, unit, dig in (("cpu_per_s", "cores", 3), ("main_thread_cpu_s", "s", 3), ("footprint_p50_mb", "MB", 1), ("hitches", "count", 0)):
    rows = [(f"{arm}", ov.get(met, {}).get(arm, []), {"on": BLUE, "noreplay": SKY, "off": ORANGE}[arm], "o" if arm != "off" else "s") for arm in ("on", "noreplay", "off")]
    charts.strip(f"{C}/overhead-{met}.svg", f"Tour, {met.replace('_', ' ')} by arm ({unit})", "One dot per tour run; arms are all instrumentation on, on without session replay, and off.", unit, rows, digits=dig)
eff = read("effects.csv") if os.path.exists(os.path.join(score, "effects.csv")) else []
N["effects"] = eff
N["runs"] = {"ok": len(ok), "all_measured": sum(r.get("measured") == measured for r in runs.values()),
             "failed": [k for k, r in runs.items() if r.get("measured") == measured and r.get("ok") != "1"]}
def fix(o):
    if isinstance(o, dict):
        return {("|".join(map(str, k)) if isinstance(k, tuple) else k): fix(v) for k, v in o.items()}
    if isinstance(o, list):
        return [fix(v) for v in o]
    return o
N = fix(N)
json.dump(N, open(os.path.join(out, "numbers.json"), "w"), indent=1, default=str)
print("charts", len(os.listdir(C)), "runs ok", len(ok))
