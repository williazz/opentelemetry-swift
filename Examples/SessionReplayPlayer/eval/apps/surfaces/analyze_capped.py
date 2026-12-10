#!/usr/bin/env python3
"""analyze_capped.py <config.json> <out.json>: analyze_surfaces.py with every pixel-diff measure capped to the scripted window.

Step i counts from max(t_i + 1.5 s, done_i) to done_i + wait_i, where wait_i is the scenario's scripted wait. Time spent
executing actions, waiting for elements, after the last step's wait (flush) and after the run is out of every measure."""
import csv, json, statistics, sys, random
from pathlib import Path

cfg = json.load(open(sys.argv[1]))
EXCLUDE_MS = 1500
B = 10000
rng = random.Random(49752)
med = statistics.median

def records(logs):
    out = []
    for line in open(logs):
        req = json.loads(line)
        for rl in req.get("resourceLogs", []):
            for sl in rl.get("scopeLogs", []):
                for lr in sl.get("logRecords", []):
                    name = lr.get("eventName") or next((a["value"].get("stringValue") for a in lr.get("attributes", []) if a["key"] == "event.name"), None)
                    body = lr.get("body", {}).get("stringValue")
                    if not body or not name or "replay" not in name:
                        continue
                    out.append((int(lr.get("timeUnixNano", 0)) // 1_000_000, name, body))
    return sorted(out)

def wire(run):
    recs = records(run / "logs.jsonl")
    span_ms = recs[-1][0] - recs[0][0]
    st = [s for s in (json.loads(b).get("st") for _, n, b in recs if not n.endswith("resource")) if s]
    total = sum(len(b.encode()) for _, _, b in recs)
    return {"main_share_pct": 100 * (st[-1][1] if st else 0) / (span_ms * 1000), "kb_per_min": total / 1024 / (span_ms / 60000)}

def steps_of(run):
    return [(s["t_epoch_ms"], s["screen_label"]) for s in json.load(open(run / "run.json"))["steps"]]

SCENARIO = None

def windows_of(run):
    steps = [s for s in json.load(open(run / "run.json"))["steps"] if not s.get("unconfirmed")]
    waits = [st.get("wait", 2) for st in SCENARIO["steps"]]
    assert len(steps) == len(waits), (run, len(steps), len(waits))
    return [(max(s["t_epoch_ms"] + EXCLUDE_MS, s["done_epoch_ms"]), s["done_epoch_ms"] + w * 1000, s["screen_label"]) for s, w in zip(steps, waits)]

def per_screen(run, viewer):
    path = run / "eval" / f"motion-{viewer}.csv"
    if not path.exists():
        return None, None
    wins = windows_of(run)
    allv, by = [], {}
    for r in csv.DictReader(open(path)):
        if r["pixel_diff"] in ("", None):
            continue
        v = 100 * float(r["pixel_diff"]); t = float(r["app_ms"])
        lb = next((l for a, b, l in wins if a <= t < b), None)
        if lb is None:
            continue
        allv.append(v)
        by.setdefault(lb, []).append(v)
    return (med(allv) if allv else None), {k: med(v) for k, v in by.items()}

def validity(run, screens):
    rows = list(csv.DictReader(open(run / "eval" / "frames.csv"))) if (run / "eval" / "frames.csv").exists() else None
    if rows is None:
        return False, "unscored"
    pts = [float(r["video_pts_ms"]) for r in rows]
    dt = med([b - a for a, b in zip(pts, pts[1:])]) / 1000
    missing = [f"{s} {sum(1 for r in rows if r['video_label'] == s) * dt:.1f}s" for s in screens
               if sum(1 for r in rows if r["video_label"] == s) * dt < 2]
    return (not missing), ", ".join(missing)

def lag_ms(run):
    p50 = json.load(open(run / "eval" / "summary.json")).get("lag", {}).get("stats_s", {}).get("p50")
    return None if p50 is None else 1000 * p50

def screen_effect(base, treat, labels):
    diffs = []
    for s in labels:
        a = [r[s] for r in base if s in r]; b = [r[s] for r in treat if s in r]
        if a and b: diffs.append(med(b) - med(a))
    return med(diffs) if diffs else None

def boot(fn, base, treat):
    est = fn(base, treat)
    if est is None: return None
    bs = []
    for _ in range(B):
        v = fn([rng.choice(base) for _ in base], [rng.choice(treat) for _ in treat])
        if v is not None: bs.append(v)
    bs.sort()
    return {"est": est, "lo": bs[int(0.025 * len(bs))], "hi": bs[int(0.975 * len(bs)) - 1], "n": (len(base), len(treat))}

result = {}
for app in cfg["apps"]:
    root = Path(app["dir"]); surfaces = set(app["surfaces"])
    SCENARIO = json.load(open(app["scenario"]))
    runs = {}
    for run in sorted(p for p in root.iterdir() if (p / "run.json").exists() and (p / "recording.mp4").exists()):
        arm = json.load(open(run / "run.json"))["arm"]
        scen = {lb for _, lb in steps_of(run) if lb in surfaces} - set(app.get("unchecked", []))
        ok, why = validity(run, sorted(scen))
        m = {"arm": arm, "valid": ok, "invalid_reason": why}
        if ok:
            m.update(wire(run)); m["lag_ms"] = lag_ms(run)
            m["all_pp"], m["screens"] = per_screen(run, "v1new")
            m["old_all_pp"], _ = per_screen(run, "v1old")
        runs[run.name] = m
    valid = [v for v in runs.values() if v["valid"]]
    arms = sorted({v["arm"] for v in valid})
    other_labels = sorted({s for v in valid for s in (v["screens"] or {})} - surfaces)
    surf_labels = sorted({s for v in valid for s in (v["screens"] or {})} & surfaces)
    def arm_runs(a): return [v for v in valid if v["arm"] == a]
    per_arm = {}
    for a in arms:
        rs = arm_runs(a)
        per_arm[a] = {"n": len(rs), "all_pp": med([r["all_pp"] for r in rs]),
                      "lag_ms": med([r["lag_ms"] for r in rs if r["lag_ms"] is not None]) if any(r["lag_ms"] is not None for r in rs) else None,
                      "main_share_pct": med([r["main_share_pct"] for r in rs]), "kb_per_min": med([r["kb_per_min"] for r in rs]),
                      "screens": {s: med([r["screens"][s] for r in rs if s in r["screens"]]) for s in surf_labels + other_labels if any(s in r["screens"] for r in rs)}}
    effects = {}
    for base, treat in app["comparisons"]:
        if base not in arms or treat not in arms: continue
        b, t = arm_runs(base), arm_runs(treat)
        sc = lambda labels: (lambda x, y: screen_effect([r["screens"] for r in x], [r["screens"] for r in y], labels))
        scalar = lambda key: (lambda x, y: (med([r[key] for r in y if r[key] is not None]) - med([r[key] for r in x if r[key] is not None])) if any(r[key] is not None for r in x) and any(r[key] is not None for r in y) else None)
        effects[f"{treat}-{base}"] = {"surface_pp": boot(sc(surf_labels), b, t), "other_pp": boot(sc(other_labels), b, t),
                                      "all_pp": boot(scalar("all_pp"), b, t), "lag_ms": boot(scalar("lag_ms"), b, t),
                                      "main_share_pp": boot(scalar("main_share_pct"), b, t), "kb_per_min": boot(scalar("kb_per_min"), b, t)}
    if "A" in arms:
        pairs = [(r["old_all_pp"], r["all_pp"]) for r in arm_runs("A") if r.get("old_all_pp") is not None]
        if pairs:
            d = [y - x for x, y in pairs]
            bs = sorted(med([rng.choice(d) for _ in d]) for _ in range(B))
            effects["viewer_new-old_on_A"] = {"est": med(d), "lo": bs[int(0.025 * B)], "hi": bs[int(0.975 * B) - 1], "n": (len(d), len(d))}
    result[app["name"]] = {"runs": runs, "per_arm": per_arm, "effects": effects, "surface_labels": surf_labels, "other_labels": other_labels,
                           "invalid": {k: (v["arm"], v["invalid_reason"]) for k, v in runs.items() if not v["valid"]}}
json.dump(result, open(sys.argv[2], "w"), indent=1)
for name, r in result.items():
    print("==", name, "valid", {a: p["n"] for a, p in r["per_arm"].items()}, "invalid", r["invalid"])
