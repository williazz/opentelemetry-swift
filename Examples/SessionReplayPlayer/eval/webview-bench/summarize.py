"""Summarizes data/runs.csv: per page and pooled p50 [95% bootstrap CI] per arm, rrweb - own, and the verdict.

    python3 summarize.py data/runs.csv [--label measured] [--out data/summary.json]
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import random
from collections import defaultdict

METRICS = ["fidelity", "raw_bytes_per_min", "gzip_bytes_per_min", "snapshot_bytes", "recorder_ms_per_min",
           "longest_recorder_ms", "long_frames"]
ARMS = ["own", "rrweb", "rrweb-masked", "off"]
RESAMPLES = 10000
SEED = 7115


def median(xs: list[float]) -> float:
    s = sorted(xs)
    n = len(s)
    return s[n // 2] if n % 2 else (s[n // 2 - 1] + s[n // 2]) / 2


def ci(samples: list[float]) -> tuple[float, float]:
    s = sorted(samples)
    return s[int(0.025 * len(s))], s[int(0.975 * len(s)) - 1]


def resample(rng: random.Random, xs: list[float]) -> list[float]:
    return [xs[rng.randrange(len(xs))] for _ in xs]


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("csv")
    parser.add_argument("--label", default="measured")
    parser.add_argument("--out", default=None)
    args = parser.parse_args()
    rng = random.Random(SEED)
    data: dict[tuple[str, str, str], list[float]] = defaultdict(list)
    pages: list[str] = []
    for row in csv.DictReader(open(args.csv)):
        if row["label"] != args.label:
            continue
        if row["page"] not in pages:
            pages.append(row["page"])
        for metric in METRICS:
            if row[metric] != "":
                data[(row["page"], row["arm"], metric)].append(float(row[metric]))

    summary: dict = {"per_page": {}, "pooled": {}, "diff": {}, "n": {}}
    for page in pages:
        for arm in ARMS:
            summary["n"][f"{page}/{arm}"] = len(data[(page, arm, "gzip_bytes_per_min")])
            for metric in METRICS:
                xs = data[(page, arm, metric)]
                if not xs:
                    continue
                boots = [median(resample(rng, xs)) for _ in range(RESAMPLES)]
                summary["per_page"][f"{page}/{arm}/{metric}"] = [median(xs), *ci(boots)]
        for metric in METRICS:
            own, rr = data[(page, "own", metric)], data[(page, "rrweb", metric)]
            if own and rr:
                boots = [median(resample(rng, rr)) - median(resample(rng, own)) for _ in range(RESAMPLES)]
                summary["diff"][f"{page}/{metric}"] = [median(rr) - median(own), *ci(boots)]

    complete = [p for p in pages if all(data[(p, a, "gzip_bytes_per_min")] for a in ("own", "rrweb"))]
    for arm in ARMS:
        for metric in METRICS:
            strata = [data[(p, arm, metric)] for p in complete if data[(p, arm, metric)]]
            if len(strata) != len(complete):
                continue
            pooled = [x for xs in strata for x in xs]
            boots = [median([x for xs in strata for x in resample(rng, xs)]) for _ in range(2000)]
            summary["pooled"][f"{arm}/{metric}"] = [median(pooled), *ci(boots)]

    def fidelity_delta(draw) -> float:
        return sum(median(draw(data[(p, "rrweb", "fidelity")])) - median(draw(data[(p, "own", "fidelity")])) for p in complete) / len(complete) * 100

    def log_ratio(metric: str, draw) -> float:
        logs = []
        for p in complete:
            own, rr = median(draw(data[(p, "own", metric)])), median(draw(data[(p, "rrweb", metric)]))
            logs.append(math.log(max(own, 1e-9) / max(rr, 1e-9)))
        return math.exp(sum(logs) / len(logs))

    same = lambda xs: xs
    boot = lambda xs: resample(rng, xs)
    rule = {
        "fidelity_delta_pp": [fidelity_delta(same), *ci([fidelity_delta(boot) for _ in range(RESAMPLES)])],
        "gzip_ratio_own_over_rrweb": [log_ratio("gzip_bytes_per_min", same), *ci([log_ratio("gzip_bytes_per_min", boot) for _ in range(RESAMPLES)])],
        "cost_ratio_own_over_rrweb": [log_ratio("recorder_ms_per_min", same), *ci([log_ratio("recorder_ms_per_min", boot) for _ in range(RESAMPLES)])],
        "pages": complete,
    }
    fidelity_win = rule["fidelity_delta_pp"][0] >= 1 and rule["fidelity_delta_pp"][1] > 0
    bytes_ok = rule["gzip_ratio_own_over_rrweb"][0] <= 1.25
    cost_ok = rule["cost_ratio_own_over_rrweb"][0] <= 1.25
    outright = all(summary["diff"][f"{p}/fidelity"][1] > 0 for p in complete)
    if fidelity_win and bytes_ok and cost_ok:
        verdict = "own"
    elif outright:
        verdict = "own (guardrail breached, fidelity won on every page)"
    else:
        verdict = "rrweb"
    rule.update(fidelity_win=fidelity_win, bytes_ok=bytes_ok, cost_ok=cost_ok, own_wins_every_page=outright, verdict=verdict)
    summary["rule"] = rule
    text = json.dumps(summary, indent=1)
    if args.out:
        open(args.out, "w").write(text + "\n")
    print(json.dumps(rule, indent=1))


if __name__ == "__main__":
    main()
