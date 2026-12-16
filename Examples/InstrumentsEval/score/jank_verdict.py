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
import os
import statistics

import stats


def load(path):
    return list(csv.DictReader(open(path))) if os.path.exists(path) else []


def num(row, key):
    value = row.get(key)
    return float(value) if value not in (None, "") else None


def p50(values):
    values = [v for v in values if v is not None]
    return statistics.median(values) if values else None


def otlp_per_min(runs_dir, scenario):
    """OTLP bytes the fault server received per minute of recording, one value per run."""
    out = []
    for run in sorted(glob.glob(os.path.join(runs_dir, "r*-%s" % scenario))):
        info = json.load(open(os.path.join(run, "run.json")))
        server = os.path.join(run, "server.jsonl")
        if not os.path.exists(server):
            continue
        total = sum(json.loads(line).get("bytes", 0) for line in open(server) if '"otlp"' in line)
        minutes = (info["record_ended_ns"] - info["record_started_ns"]) / 6e10
        out.append(total / minutes)
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", required=True)
    parser.add_argument("--after", required=True)
    parser.add_argument("--runs-base", required=True)
    parser.add_argument("--runs-after", required=True)
    parser.add_argument("--aa", help="score dir of the base-aa arm (tour-noreplay only)")
    args = parser.parse_args()

    jank = [r for r in load(os.path.join(args.after, "pairs.csv")) if r["signal"] == "jank"]
    runs = sorted({r["run_id"] for r in jank})
    results = []

    def rule(number, ok, detail):
        results.append(ok)
        print("%2d %s %s" % (number, "PASS" if ok else "FAIL", detail))

    def phase(name):
        return [r for r in jank if r["window"] == name]

    ratios = {}
    for name in ("stall60", "commit", "static"):
        ratios[name] = p50([num(r, "o_missed_frames") / num(r, "x_counted_misses")
                            for r in phase(name) if num(r, "x_counted_misses")])
    rule(1, all(v is not None and 0.85 <= v <= 1.15 for v in ratios.values()),
         "missed refreshes SDK/truth p50: %s" % {k: v and round(v, 3) for k, v in ratios.items()})

    fired = {name: sum(1 for r in phase(name) if num(r, "o_events")) for name in ("stall60", "commit")}
    rule(2, all(fired[n] == len(phase(n)) == len(runs) for n in fired), "fired: %s of %d" % (fired, len(runs)))

    quiet = phase("stall12") + phase("control")
    events = sum(num(r, "o_events") or 0 for r in quiet)
    worst = max([num(r, "o_missed_frames") or 0 for r in quiet] or [0])
    rule(3, events <= max(1, len(runs) // 5) and worst <= 5, "stall12+control events %d over %d windows, max missed %d" % (events, len(quiet), worst))

    share = lambda name: p50([num(r, "o_commit_hitches") / num(r, "o_frames") for r in phase(name) if num(r, "o_frames")])
    commit_share, stall_share = share("commit"), share("stall60")
    rule(4, commit_share is not None and commit_share >= 0.9 and (stall_share or 0) <= 0.1,
         "commit-hitch share: commit %s, stall60 %s" % (commit_share, stall_share))

    scored = [r for r in jank if r.get("o_fps")]
    fps_err = max([abs(num(r, "o_fps") - num(r, "x_fps")) for r in scored] or [99])
    device = [abs(num(r, "o_fps") - num(r, "x_device_fps")) for r in scored if r.get("x_device_fps")]
    rule(5, fps_err <= 2 and (not device or max(device) <= 5),
         "update rate max |err| %.2f fps (UpdateSequence), %s (Core Animation FPS)" % (fps_err, device and round(max(device), 2)))

    commit_ratio = p50([num(r, "o_commit_ms") / num(r, "x_commit_ms") for r in phase("commit") if num(r, "x_commit_ms")])
    small = [r for r in phase("stall60") + phase("static") if r.get("o_commit_ms") and r.get("x_commit_ms")]
    small_ok = all(abs(num(r, "o_commit_ms") - num(r, "x_commit_ms")) <= 5 or
                   0.5 <= num(r, "o_commit_ms") / max(num(r, "x_commit_ms"), 1e-9) <= 2 for r in small)
    rule(6, commit_ratio is not None and 0.8 <= commit_ratio <= 1.25 and small_ok,
         "commit time SDK/truth p50 in commit %s; small windows ok %s" % (commit_ratio and round(commit_ratio, 3), small_ok))

    refresh = [(num(r, "o_refresh_hz"), num(r, "x_refresh_hz")) for r in scored]
    rule(7, bool(refresh) and all(o == round(x) for o, x in refresh), "refresh SDK vs truth: %s" % sorted(set(refresh)))

    def overhead(name, arms=None):
        arms = arms or (("base", args.base), ("after", args.after))
        out = {}
        for arm, path in arms:
            out[arm] = [num(r, "value") for r in load(os.path.join(path, "metrics.csv"))
                        if r["signal"] == "overhead" and r["metric"] == name and r["scenario"] == "tour-noreplay"]
        diff = (p50(out["after"]) or 0) - (p50(out["base"]) or 0)
        ci = stats.bootstrap_median_difference([v for v in out["after"] if v is not None],
                                               [v for v in out["base"] if v is not None])
        return diff, ci, out

    for number, name, limit, unit in ((8, "main_thread_cpu_s", 0.056, "s"), (9, "cpu_per_s", 0.01, "cores"),
                                      (10, "footprint_p50_mb", 2.0, "MB")):
        diff, ci, _ = overhead(name)
        detail = "%s after-base p50 %+.4f %s (95%% CI %s), limit %+g" % (name, diff, unit, ci, limit)
        aa = overhead(name, (("base", args.base), ("after", args.aa)))[0] if args.aa else None
        if aa is not None and abs(aa) > limit:
            print("%2d REPORTED %s; A/A p50 %+.4f exceeds the limit" % (number, detail, aa))
            continue
        rule(number, diff <= limit, detail + ("; A/A p50 %+.4f" % aa if aa is not None else "; no A/A arm"))

    hangs = overhead("hangs")[2]
    missed_diff = overhead("missed_frames")[0]
    rule(11, sum(v or 0 for v in hangs["after"]) == sum(v or 0 for v in hangs["base"]) and missed_diff <= 1,
         "hangs base %s after %s; missed_frames p50 diff %+.1f" % (sum(v or 0 for v in hangs["base"]),
                                                                   sum(v or 0 for v in hangs["after"]), missed_diff))

    payload = {s: (p50(otlp_per_min(args.runs_after, s)) or 0) - (p50(otlp_per_min(args.runs_base, s)) or 0)
               for s in ("jank", "tour-noreplay")}
    rule(12, all(v <= 20_000 for v in payload.values()), "OTLP bytes/min after-base: %s" % {k: round(v) for k, v in payload.items()})

    print("VERDICT", "PASS" if all(results) else "FAIL", "(%d runs)" % len(runs))


if __name__ == "__main__":
    main()
