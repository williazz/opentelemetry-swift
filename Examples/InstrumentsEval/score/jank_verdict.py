#!/usr/bin/env python3
"""Applies thesis-jank.md's pass rule to one phone's scored runs.

    python3 score/jank_verdict.py --base <score dir> --after <score dir> --aa <score dir> \
        --runs-base <runs dir> --runs-after <runs dir>

Each score dir is score.py's output for one arm's runs on one phone; --aa is the base-aa arm's. Prints one line per rule and
the verdict.
"""
import argparse
import csv
import glob
import json
import math
import os
import statistics
from collections import Counter, defaultdict

import stats

ACTIVE_PHASES = ("stall60", "commit", "static")


def load(path):
    with open(path, newline="") as source:
        return list(csv.DictReader(source))


def num(row, key):
    if row.get(key) in (None, ""):
        raise ValueError(f"missing {key} in {row.get('run_id', 'payload')}")
    value = float(row[key])
    if not math.isfinite(value) or value < 0:
        raise ValueError(f"invalid {key}")
    return value


def ledger(directory, scenario):
    runs = {}
    for row in load(os.path.join(directory, "runs.csv")):
        if row["scenario"] != scenario:
            continue
        name = row["run_id"]
        if not name or name in runs or row["measured"] != "1" or row["ok"] != "1":
            raise ValueError(f"invalid or duplicate {scenario} run in {directory}")
        runs[name] = row
    if len({int(r["round"]) for r in runs.values()}) != len(runs) or len(runs) < 10:
        raise ValueError(f"need at least ten distinct {scenario} rounds in {directory}")
    return runs


def otlp_per_min(runs_dir, scenario, runs):
    """OTLP bytes the fault server received per minute of recording, one value per run."""
    out = []
    paths = sorted(glob.glob(os.path.join(runs_dir, "r*-%s" % scenario)))
    if {os.path.basename(p) for p in paths} != runs.keys():
        raise ValueError(f"{scenario} payload runs do not match scores in {runs_dir}")
    for run in paths:
        row = runs[os.path.basename(run)]
        with open(os.path.join(run, "run.json")) as source:
            info = json.load(source)
        if (info.get("failed") or info["scenario"] != scenario or info["round"] != int(row["round"])
                or info["seed"] != int(row["seed"]) or info.get("measured", 1) != 1
                or info["record_started_ns"] != int(row["started_ns"])):
            raise ValueError(f"payload does not match scored run {run}")
        with open(os.path.join(run, "server.jsonl")) as source:
            total = sum(num(e, "bytes") for e in map(json.loads, source) if e["kind"] == "otlp")
        minutes = (info["record_ended_ns"] - info["record_started_ns"]) / 6e10
        if not total or not math.isfinite(minutes) or minutes <= 0:
            raise ValueError(f"missing OTLP payload or invalid recording duration in {run}")
        out.append(total / minutes)
    return out


def accuracy(directory, runs):
    rows = [r for r in load(os.path.join(directory, "pairs.csv")) if r["signal"] == "jank"]
    windows = defaultdict(Counter)
    for row in rows:
        run = row["run_id"]
        if (run not in runs or row["scenario"] != "jank" or row["measured"] != "1"
                or row["round"] != runs[run]["round"]):
            raise ValueError("unmatched jank observation")
        phase = row["window"]
        windows[run][phase] += 1
        active = phase in ACTIVE_PHASES
        row["o_events"] = num(row, "o_events")
        required = ["o_missed_frames"]
        if active:
            required.extend(["x_counted_misses", "o_frames", "o_commit_hitches"])
        if active or row["o_events"]:
            required.extend(["o_fps", "x_fps", "o_refresh_hz", "x_refresh_hz", "o_commit_ms", "x_commit_ms"])
        if row.get("x_device_fps"):
            required.append("x_device_fps")
        for key in required:
            row[key] = num(row, key)
        if active:
            if not row["x_counted_misses"] or not row["o_frames"]:
                raise ValueError(f"missing frame denominator in {run} {phase}")
            if phase == "commit" and not row["x_commit_ms"]:
                raise ValueError(f"missing commit truth in {run}")
    expected = Counter(stall60=1, stall12=1, commit=1, static=1, control=4)
    if any(windows[run] != expected for run in runs):
        raise ValueError("expected four phases and four controls per jank run")
    return rows


def tour_metrics(directory, runs, aa=False):
    names = ["main_thread_cpu_s", "cpu_per_s", "footprint_p50_mb"]
    if not aa:
        names.extend(["hangs", "missed_frames"])
    by_run = defaultdict(dict)
    for row in load(os.path.join(directory, "metrics.csv")):
        if row["signal"] != "overhead" or row["scenario"] != "tour-noreplay":
            continue
        run, name = row["run_id"], row["metric"]
        if name not in names and name != "cpu_s":
            continue
        if run not in runs or row["measured"] != "1" or row["round"] != runs[run]["round"] or name in by_run[run]:
            raise ValueError(f"unmatched or duplicate {name} in {directory}")
        by_run[run][name] = row
    values = defaultdict(list)
    for run in runs:
        rows = by_run[run]
        missing = set(names + ["cpu_s"]) - rows.keys()
        if missing:
            raise ValueError(f"missing {sorted(missing)} in {run}")
        duration = num(rows["cpu_s"], "window_s")
        if not duration:
            raise ValueError(f"empty tour window in {run}")
        for name in names:
            value = num(rows[name], "value")
            if name == "main_thread_cpu_s":
                values["main_thread_share_pp"].append(100 * value / duration)
            else:
                values[name].append(value)
    return values


def inputs(args):
    if not args.aa:
        raise ValueError("missing base-aa score directory")
    if (len({os.path.realpath(p) for p in (args.base, args.after, args.aa)}) != 3
            or os.path.samefile(args.runs_base, args.runs_after)):
        raise ValueError("each arm needs separate recordings and scores")
    tours = {arm: ledger(path, "tour-noreplay") for arm, path in
             (("base", args.base), ("after", args.after), ("aa", args.aa))}
    jank = {"base": ledger(args.base, "jank"), "after": ledger(args.after, "jank")}
    rounds = {int(r["round"]) for r in tours["base"].values()}
    for scenario in (tours, jank):
        seeds = [{int(r["round"]): int(r["seed"]) for r in runs.values()} for runs in scenario.values()]
        if any(s.keys() != rounds or s != seeds[0] for s in seeds):
            raise ValueError("unmatched rounds or seeds across arms")
    rows = accuracy(args.after, jank["after"])
    metrics = {arm: tour_metrics(getattr(args, arm), runs, arm == "aa") for arm, runs in tours.items()}
    payload = {}
    for scenario, runs in (("jank", jank), ("tour-noreplay", tours)):
        after = otlp_per_min(args.runs_after, scenario, runs["after"])
        base = otlp_per_min(args.runs_base, scenario, runs["base"])
        payload[scenario] = statistics.median(after) - statistics.median(base)
    return rows, metrics, payload


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", required=True)
    parser.add_argument("--after", required=True)
    parser.add_argument("--runs-base", required=True)
    parser.add_argument("--runs-after", required=True)
    parser.add_argument("--aa", help="score dir of the base-aa arm (tour-noreplay only)")
    args = parser.parse_args()

    try:
        jank, metrics, payload = inputs(args)
    except (OSError, ValueError, KeyError, TypeError, OverflowError, csv.Error) as error:
        print("VERDICT INVALID (incomplete inputs: %s)" % error)
        return 1
    runs = sorted({r["run_id"] for r in jank})
    results = []
    unresolved = False
    p50 = statistics.median

    def rule(number, ok, detail):
        results.append(ok)
        print("%2d %s %s" % (number, "PASS" if ok else "FAIL", detail))

    def phase(name):
        return [r for r in jank if r["window"] == name]

    ratios = {}
    for name in ACTIVE_PHASES:
        ratios[name] = p50(r["o_missed_frames"] / r["x_counted_misses"] for r in phase(name))
    rule(1, all(0.85 <= v <= 1.15 for v in ratios.values()),
         "missed refreshes SDK/truth p50: %s" % {k: v and round(v, 3) for k, v in ratios.items()})

    fired = {name: sum(1 for r in phase(name) if r["o_events"]) for name in ("stall60", "commit")}
    rule(2, all(fired[n] == len(phase(n)) == len(runs) for n in fired), "fired: %s of %d" % (fired, len(runs)))

    quiet = phase("stall12") + phase("control")
    events = sum(r["o_events"] for r in quiet)
    worst = max(r["o_missed_frames"] for r in quiet)
    rule(3, events <= max(1, len(runs) // 5) and worst <= 5, "stall12+control events %d over %d windows, max missed %d" % (events, len(quiet), worst))

    share = lambda name: p50(r["o_commit_hitches"] / r["o_frames"] for r in phase(name))
    commit_share, stall_share = share("commit"), share("stall60")
    rule(4, commit_share >= 0.9 and stall_share <= 0.1,
         "commit-hitch share: commit %s, stall60 %s" % (commit_share, stall_share))

    scored = [r for r in jank if r["o_events"] or r["window"] in ACTIVE_PHASES]
    fps_err = max(abs(r["o_fps"] - r["x_fps"]) for r in scored)
    device = [abs(r["o_fps"] - r["x_device_fps"]) for r in scored if r.get("x_device_fps") not in ("", None)]
    rule(5, fps_err <= 2,
         "update rate max |err| %.2f fps (UpdateSequence); Core Animation FPS %s, reported only" % (fps_err, device and round(max(device), 2)))

    commit_ratio = p50(r["o_commit_ms"] / r["x_commit_ms"] for r in phase("commit"))
    small = phase("stall60") + phase("static")
    small_ok = all(abs(r["o_commit_ms"] - r["x_commit_ms"]) <= 5 or
                   0.5 <= r["o_commit_ms"] / max(r["x_commit_ms"], 1e-9) <= 2 for r in small)
    rule(6, 0.8 <= commit_ratio <= 1.25 and small_ok,
         "commit time SDK/truth p50 in commit %s; small windows ok %s" % (commit_ratio and round(commit_ratio, 3), small_ok))

    refresh = [(r["o_refresh_hz"], r["x_refresh_hz"]) for r in scored]
    rule(7, all(abs(o - x) <= 1 for o, x in refresh), "refresh SDK vs truth: %s" % sorted(set(refresh)))

    base, after, aa = metrics["base"], metrics["after"], metrics["aa"]
    for number, name, limit, unit in ((8, "main_thread_share_pp", 0.2, "pp"), (9, "cpu_per_s", 0.01, "cores"),
                                      (10, "footprint_p50_mb", 2.0, "MB")):
        diff = p50(after[name]) - p50(base[name])
        ci = stats.bootstrap_median_difference(after[name], base[name])
        detail = "%s after-base p50 %+.4f %s (95%% CI %s), limit %+g" % (name, diff, unit, ci, limit)
        noise = p50(aa[name]) - p50(base[name])
        if abs(noise) > limit and not math.isclose(abs(noise), limit, rel_tol=1e-12):
            print("%2d REPORTED %s; A/A p50 %+.4f exceeds the limit" % (number, detail, noise))
            unresolved = True
            continue
        rule(number, diff <= limit or math.isclose(diff, limit, rel_tol=1e-12), detail + "; A/A p50 %+.4f" % noise)

    missed_diff = p50(after["missed_frames"]) - p50(base["missed_frames"])
    rule(11, sum(after["hangs"]) == sum(base["hangs"]) and missed_diff <= 1,
         "hangs base %s after %s; missed_frames p50 diff %+.1f" % (sum(base["hangs"]), sum(after["hangs"]), missed_diff))
    rule(12, all(v <= 20_000 for v in payload.values()), "OTLP bytes/min after-base: %s" % {k: round(v) for k, v in payload.items()})

    verdict = "FAIL" if not all(results) else "UNRESOLVED" if unresolved else "PASS"
    print("VERDICT", verdict, "(%d runs)" % len(runs))
    return int(verdict != "PASS")


if __name__ == "__main__":
    raise SystemExit(main())
