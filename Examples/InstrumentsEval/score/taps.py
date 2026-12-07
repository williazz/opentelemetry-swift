#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Scores InteractionInstrumentation on the `taps-on` and `taps-off` runs.

Truth per tap: the harness's AXe tap (target, point, time), the app's `dispatch` signpost interval
around the touch-up event, and the `tapped` signpost the tapped widget's own action wrote. Each OTel
`app.widget.click` or `app.screen.click` is paired with the tap whose touch-up dispatch is nearest.
Cost per tap is the difference of median dispatch durations, `taps-on` minus `taps-off`.

  score/taps.py <runs dir>... --out <dir>
"""

import argparse
import csv
import glob
import json
import os
import re
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stats  # noqa: E402
import xctrace_tables as X  # noqa: E402
from run_data import EVAL_SUBSYSTEM, Run  # noqa: E402

SCOPES = {"taps": "io.opentelemetry.interaction", "replaytaps": "io.opentelemetry.sessionreplay"}
CLICK_EVENTS = ("app.widget.click", "app.screen.click")
INTERACTION_FRAMES = re.compile(r"\b(InteractionInstrumentation|WidgetResolver|UIEventHook|TapEmitter|TapTracker|WidgetMarkerView)\.")
ORIGINAL_DISPATCH = re.compile(r"\[UIApplication sendEvent:\]")


def in_interaction_code(stack):
    """Whether a sample's innermost frames are the instrumentation's own work: the hook's replacement
    wraps the original `sendEvent:`, so a sample below the original belongs to the app and UIKit."""
    for name in stack:
        if ORIGINAL_DISPATCH.search(name):
            return False
        if INTERACTION_FRAMES.search(name):
            return True
    return False
PAIR_WINDOW_S = 0.25
TRUTH_WINDOW_S = 0.4


def dispatches(run):
    out = []
    for r in run.intervals():
        if r.text("subsystem") == EVAL_SUBSYSTEM and r.text("name") == "dispatch":
            phase = (r.text("start-message") or "").replace("phase=", "").strip()
            out.append((r.num("start") / 1e9, r.num("duration") / 1e9, phase))
    return sorted(set(out))


def score_run(run):
    layout_path = os.path.join(run.dir, "taplab.json")
    if not run.aligned or not os.path.exists(layout_path):
        return [], {"run_id": run.id, "arm": run.info["arm"], "ok": 0}
    layout = {t["name"]: t for t in json.load(open(layout_path))["targets"]}
    taps = [a for a in run.info["actions"] if a.get("action") == "tap" and a.get("status") == 0]
    ups = [d for d in dispatches(run) if d[2] == "ended"]
    downs = [d for d in dispatches(run) if d[2] == "began"]
    tapped = [(r.num("time") / 1e9, (r.text("message") or "").replace("target=", "").strip()) for r in run.eval_events("tapped")]
    scope = SCOPES.get(run.info["arm"])
    clicks = sorted((c for c in run.logs if c["scope"] == scope and c["event_name"] in CLICK_EVENTS),
                    key=lambda c: c["time_ns"])

    rows, used_up, used_click = [], set(), set()
    for tap in taps:
        start, end = run.t(tap["requested_ns"]), run.t(tap["returned_ns"]) + 0.5
        up = next((d for d in ups if start <= d[0] <= end and d[0] not in used_up), None)
        if up:
            used_up.add(up[0])
        down = None
        if up:
            down = max((d for d in downs if start <= d[0] <= up[0]), default=None, key=lambda d: d[0])
        target = layout.get(tap["target"], {"name": tap["target"], "isWidget": False})
        truth = None
        if up:
            truth = next((t for t, name in tapped if name == target["name"] and up[0] - 0.05 <= t <= up[0] + TRUTH_WINDOW_S), None)
        click = None
        if up:
            best = None
            for index, c in enumerate(clicks):
                if index in used_click:
                    continue
                error = run.t(c["time_ns"]) - up[0]
                if abs(error) <= PAIR_WINDOW_S and (best is None or abs(error) < abs(best[1])):
                    best = (index, error)
            if best:
                used_click.add(best[0])
                click = clicks[best[0]]
        attributes = click["attributes"] if click else {}
        scale = tap.get("scale") or 1
        coordinate_error = None
        if "app.screen.coordinate.x" in attributes:
            dx = attributes["app.screen.coordinate.x"] / scale - tap["x"]
            dy = attributes["app.screen.coordinate.y"] / scale - tap["y"]
            coordinate_error = round((dx * dx + dy * dy) ** 0.5, 3)
        expected_event = "app.widget.click" if target.get("isWidget") else "app.screen.click"
        rows.append({
            "run_id": run.id, "arm": run.info["arm"], "round": run.info["round"],
            "target": target["name"], "toolkit": target.get("toolkit"), "identified": int(bool(target.get("identifier"))),
            "is_widget": int(bool(target.get("isWidget"))),
            "handled": int(truth is not None) if target.get("isWidget") else None,
            "up_dispatch_ms": round(up[1] * 1e3, 4) if up else None,
            "down_dispatch_ms": round(down[1] * 1e3, 4) if down else None,
            "otel_event": click["event_name"] if click else None,
            "detected": int(click is not None),
            "event_correct": int(click is not None and click["event_name"] == expected_event),
            "widget_id": attributes.get("app.widget.id"),
            "id_exact": int(attributes.get("app.widget.id") == target.get("identifier")) if target.get("identifier") else None,
            "widget_name": attributes.get("app.widget.name"),
            "name_correct": int(attributes.get("app.widget.name") == target.get("label")) if click and target.get("label") and target.get("isWidget") else None,
            "screen_id": attributes.get("app.screen.id"),
            "coordinate_error_pt": coordinate_error,
            "time_error_ms": round((run.t(click["time_ns"]) - up[0]) * 1e3, 3) if click and up else None,
        })
    unpaired = [c for i, c in enumerate(clicks) if i not in used_click]
    window_start, window_end = run.window()
    interaction_main_s, interaction_all_s, main_s = 0.0, 0.0, 0.0
    for r in run.table("time-profile"):
        t = r.num("time") / 1e9
        if not (window_start <= t < window_end) or not (run.is_app(r, "process") or run.is_app(r, "thread")):
            continue
        weight = (r.num("weight") or 1_000_000) / 1e9
        is_main = "Main Thread" in (r.text("thread") or "")
        if is_main:
            main_s += weight
        if in_interaction_code(X.frames(r.get("stack"), r.by_id)):
            interaction_all_s += weight
            if is_main:
                interaction_main_s += weight
    hangs = [r for r in run.table("potential-hangs") if run.is_app(r) and window_start <= r.num("start") / 1e9 < window_end]
    accessibility = next((m for _, m in run.marks() if m.startswith("accessibility ")), None)
    summary = {
        "run_id": run.id, "arm": run.info["arm"], "round": run.info["round"], "ok": 1, "taps": len(taps),
        "clicks": len(clicks), "unpaired_clicks": len(unpaired), "main_thread_cpu_s": round(main_s, 4),
        "interaction_main_cpu_s": round(interaction_main_s, 5), "interaction_cpu_s": round(interaction_all_s, 5),
        "hangs": len(hangs), "accessibility": accessibility,
    }
    return rows, summary


def rate(rows, field):
    values = [r[field] for r in rows if r[field] is not None]
    k, n = sum(values), len(values)
    lo, hi = stats.wilson(k, n)
    return {"k": k, "n": n, "rate": round(k / n, 4) if n else None,
            "ci": [round(lo, 4), round(hi, 4)] if n else None}


def accuracy(on):
    result = {}
    handled = [r for r in on if r["handled"] != 0]
    result["accuracy"] = {
        "detected": rate(handled, "detected"),
        "event_correct": rate(handled, "event_correct"),
        "id_exact_identified": rate(handled, "id_exact"),
        "name_correct": rate(handled, "name_correct"),
    }
    by_target = defaultdict(list)
    for r in handled:
        by_target[r["target"]].append(r)
    per_target, owners = {}, defaultdict(set)
    for target, items in sorted(by_target.items()):
        ids = [r["widget_id"] for r in items if r["widget_id"]]
        for widget_id in set(ids):
            owners[widget_id].add(target)
        per_target[target] = {
            "taps": len(items), "detected": sum(r["detected"] for r in items),
            "event_correct": sum(r["event_correct"] for r in items),
            "handled": sum(1 for r in items if r["handled"] == 1),
            "ids": sorted(set(ids)), "names": sorted({r["widget_name"] for r in items if r["widget_name"]}),
            "toolkit": items[0]["toolkit"], "identified": items[0]["identified"], "is_widget": items[0]["is_widget"],
        }
    for target, info in per_target.items():
        info["id_stable"] = int(len(info["ids"]) == 1 and all(r["widget_id"] == info["ids"][0] for r in by_target[target]))
        info["id_unique"] = int(all(owners[i] == {target} for i in info["ids"]))
    classes = defaultdict(list)
    for r in handled:
        key = "blank" if not r["is_widget"] else "%s-%s" % (r["toolkit"], "identified" if r["identified"] else "unidentified")
        classes[key].append(r)
    result["by_class"] = {key: {"detected": rate(items, "detected"), "event_correct": rate(items, "event_correct"),
                                "id_exact": rate(items, "id_exact"), "name_correct": rate(items, "name_correct")}
                          for key, items in sorted(classes.items())}
    result["targets"] = per_target
    result["unverified_targets"] = sorted({r["target"] for r in on} - set(per_target))
    result["timing_ms"] = stats.summary([r["time_error_ms"] for r in on if r["time_error_ms"] is not None])
    result["coordinate_error_pt"] = stats.summary([r["coordinate_error_pt"] for r in on if r["coordinate_error_pt"] is not None])
    return result


def cost(on, off):
    out = {}
    for field in ("up_dispatch_ms", "down_dispatch_ms"):
        for toolkit in (None, "uikit", "swiftui"):
            a = [r[field] for r in on if r[field] is not None and toolkit in (None, r["toolkit"])]
            b = [r[field] for r in off if r[field] is not None and toolkit in (None, r["toolkit"])]
            lo, hi = stats.bootstrap_median_difference(a, b)
            key = field + (":" + toolkit if toolkit else "")
            out[key] = {"on": stats.summary(a) if toolkit is None else None,
                        "off": stats.summary(b) if toolkit is None else None, "n": [len(a), len(b)],
                        "difference_p50": round(stats.percentile(a, 0.5) - stats.percentile(b, 0.5), 4) if a and b else None,
                        "difference_ci": [round(lo, 4), round(hi, 4)] if lo is not None else None}
    return out


def analyze(rows, summaries):
    arms = sorted({s["arm"] for s in summaries})
    result = {"runs": {arm: sum(1 for s in summaries if s["arm"] == arm and s["ok"]) for arm in arms},
              "failed_runs": [s["run_id"] for s in summaries if not s["ok"]]}
    off = [r for r in rows if r["arm"] == "notaps"]
    for arm in arms:
        on = [r for r in rows if r["arm"] == arm]
        section = {"clicks_total": sum(r["detected"] for r in on)}
        if arm != "notaps":
            section.update(accuracy(on))
            section["cost_vs_notaps"] = cost(on, off)
            taps_on = sum(s["taps"] for s in summaries if s["arm"] == arm and s["ok"])
            section["sampled_interaction_cpu_us_per_tap"] = {
                "main": round(sum(s["interaction_main_cpu_s"] for s in summaries if s["arm"] == arm and s["ok"]) / taps_on * 1e6, 2) if taps_on else None,
                "all": round(sum(s["interaction_cpu_s"] for s in summaries if s["arm"] == arm and s["ok"]) / taps_on * 1e6, 2) if taps_on else None,
            }
        for field in ("main_thread_cpu_s", "hangs", "unpaired_clicks", "clicks"):
            section[field] = stats.summary([s[field] for s in summaries if s["arm"] == arm and s["ok"]])
        section["accessibility_marks"] = sorted({s["accessibility"] for s in summaries if s["arm"] == arm and s.get("accessibility")})
        result[arm] = section
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("runs", nargs="+")
    parser.add_argument("--out", required=True)
    parser.add_argument("--measured", type=int)
    args = parser.parse_args()
    rows, summaries = [], []
    for root in args.runs:
        for directory in sorted(glob.glob(os.path.join(root, "r*-taps-*"))):
            if not os.path.exists(os.path.join(directory, "run.json")):
                continue
            run = Run(directory)
            if args.measured is not None and run.info.get("measured") != args.measured:
                continue
            run_rows, summary = score_run(run)
            rows += run_rows
            summaries.append(summary)
    os.makedirs(args.out, exist_ok=True)
    for name, items in (("taps_pairs.csv", rows), ("taps_runs.csv", summaries)):
        if items:
            fields = list(dict.fromkeys(k for item in items for k in item))
            with open(os.path.join(args.out, name), "w", newline="") as f:
                writer = csv.DictWriter(f, fieldnames=fields)
                writer.writeheader()
                writer.writerows(items)
    result = analyze(rows, summaries)
    with open(os.path.join(args.out, "taps.json"), "w") as f:
        json.dump(result, f, indent=1, default=str)
    print(json.dumps({arm: {k: v for k, v in section.items() if k not in ("targets",)} if isinstance(section, dict) else section
                      for arm, section in result.items()}, indent=1, default=str))


if __name__ == "__main__":
    main()
