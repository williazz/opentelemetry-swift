#!/usr/bin/env python3
"""Compares two arms of coverage runs on a fix's primary regions and on every other region, as a fix's
thesis preregisters.

    python3 eval/coverage/compare_fix.py --base <run dir>... --new <run dir>... \\
        --primary 'Component,Component,...' [--states all] [--seed 49686] [--out result.json]

Each run dir holds eval/coverage-regions.csv from score_coverage.py. Per run, the primary statistic is
the median pixel diff over its content-arm region rows whose component is in --primary; the guard
statistic is the median over every other content-arm row on the same screens. The effect is the
difference of the per-arm medians (new minus base) with a 95 % percentile bootstrap CI over runs
(10,000 resamples). Also prints the per-region median pixel diff of each arm for the primary rows.
"""
import argparse
import csv
import json
import random
import statistics
from collections import defaultdict
from pathlib import Path


def rows(run: Path):
    path = run / "eval" / "coverage-regions.csv"
    return [r for r in csv.DictReader(open(path)) if r["masking"] == "none" and r["pixel_diff"] != ""]


def per_run(runs, primary):
    out = []
    for run in runs:
        rs = rows(Path(run))
        p = [float(r["pixel_diff"]) for r in rs if r["component"] in primary]
        g = [float(r["pixel_diff"]) for r in rs if r["component"] not in primary]
        out.append({"run": Path(run).name, "primary": statistics.median(p) if p else None,
                    "guard": statistics.median(g) if g else None, "n_primary": len(p), "n_guard": len(g)})
    return out


def effect(base, new, seed):
    base = [v for v in base if v is not None]
    new = [v for v in new if v is not None]
    rng = random.Random(seed)
    point = statistics.median(new) - statistics.median(base)
    boots = sorted(statistics.median(rng.choices(new, k=len(new))) - statistics.median(rng.choices(base, k=len(base)))
                   for _ in range(10000))
    return {"base_median": statistics.median(base), "new_median": statistics.median(new), "effect": point,
            "ci": [boots[249], boots[9750]], "n_base": len(base), "n_new": len(new)}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--base", nargs="+", required=True)
    p.add_argument("--new", nargs="+", required=True)
    p.add_argument("--primary", required=True)
    p.add_argument("--seed", type=int, default=49686)
    p.add_argument("--out")
    a = p.parse_args()
    primary = set(a.primary.split(","))
    base, new = per_run(a.base, primary), per_run(a.new, primary)
    regions = defaultdict(lambda: {"base": [], "new": []})
    for arm, runs in (("base", a.base), ("new", a.new)):
        for run in runs:
            for r in rows(Path(run)):
                if r["component"] in primary:
                    regions[(r["screen"], r["state"], r["region"])][arm].append(float(r["pixel_diff"]))
    result = {
        "primary": effect([r["primary"] for r in base], [r["primary"] for r in new], a.seed),
        "guard": effect([r["guard"] for r in base], [r["guard"] for r in new], a.seed + 1),
        "runs": {"base": base, "new": new},
        "regions": [{"screen": k[0], "state": k[1], "region": k[2],
                     "base": round(statistics.median(v["base"]), 4) if v["base"] else None,
                     "new": round(statistics.median(v["new"]), 4) if v["new"] else None}
                    for k, v in sorted(regions.items())],
    }
    text = json.dumps(result, indent=1)
    if a.out:
        Path(a.out).write_text(text)
    for name in ("primary", "guard"):
        e = result[name]
        print(f"{name}: base {e['base_median']:.4f} new {e['new_median']:.4f} effect {e['effect']*100:+.2f} pp "
              f"[{e['ci'][0]*100:+.2f}, {e['ci'][1]*100:+.2f}] (n {e['n_base']}/{e['n_new']})")


if __name__ == "__main__":
    main()
