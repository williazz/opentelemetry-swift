# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""overhead.py --base <run dir>... --branch <run dir>...: compares the tour runs of the base and branch builds on
the plan's budgets: the difference of medians, branch minus base, with a 95 % percentile bootstrap interval
(10,000 resamples per arm, seed 1353)."""
import json
import random
import statistics
import sys
from pathlib import Path

BUDGETS = {"main_thread_share_pp": 0.2, "cpu_cores": 0.01, "footprint_mb": 2.0, "payload_kb_per_min": 20.0,
           "hangs": 0.0}


def metrics(run):
    r = json.loads((Path(run) / "run.json").read_text())
    hangs_path = Path(run) / "potential-hangs.json"
    hangs = len(json.loads(hangs_path.read_text())) if hangs_path.exists() else 0
    return {
        "main_thread_share_pp": 100 * r["main_cpu_s"] / r["wall_s"],
        "cpu_cores": r["cpu_s"] / r["wall_s"],
        "footprint_mb": r["footprint_bytes"] / 1e6,
        "payload_kb_per_min": r["otlp_bytes"] / 1e3 / (r["wall_s"] / 60),
        "hangs": hangs,
    }


def bootstrap(a, b, rng):
    diffs = sorted(statistics.median(rng.choices(b, k=len(b))) - statistics.median(rng.choices(a, k=len(a)))
                   for _ in range(10_000))
    return diffs[249], diffs[9_749]


if __name__ == "__main__":
    args = sys.argv[1:]
    base = [metrics(r) for r in args[args.index("--base") + 1: args.index("--branch")]]
    branch = [metrics(r) for r in args[args.index("--branch") + 1:]]
    rng = random.Random(1353)
    out = {}
    for key, budget in BUDGETS.items():
        a, b = [m[key] for m in base], [m[key] for m in branch]
        diff = statistics.median(b) - statistics.median(a)
        low, high = bootstrap(a, b, rng)
        out[key] = {"base_p50": statistics.median(a), "branch_p50": statistics.median(b), "diff": diff,
                    "ci95": [low, high], "budget": budget, "pass": diff <= budget}
    out["pass"] = all(v["pass"] for v in out.values() if isinstance(v, dict))
    print(json.dumps(out, indent=1))
