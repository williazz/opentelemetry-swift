"""Paired effects of one viewer against another on motion_audit.py events, per motion class.

    python eval/motion_effects.py <run_dir>... --base v1 --arm v1m [--seed 47900] [--resamples 10000] [--out f.csv]

For each class, and pooled over --pool classes, the effect is the median over events of arm - base, for
progress error and |lag_ms|, with a 95 % bootstrap CI that resamples runs (a run's events share its capture
timing). An event counts when both viewers scored it and neither missed it. Also prints the share of events
each viewer misses.
"""
from __future__ import annotations

import argparse
import csv
import json
import random
from pathlib import Path
from typing import Any

import fidelity as fx

TARGETED: tuple[str, ...] = ("scroll", "back-swipe", "paging", "nav-push", "nav-pop", "sheet", "tab", "hero", "fade")


def paired(run_dir: Path, base: str, arm: str) -> list[dict[str, Any]]:
    paths = [run_dir / "eval" / f"audit-{v}.json" for v in (base, arm)]
    if not all(p.exists() for p in paths):
        return []
    a, b = ({e["event"]: e for e in json.loads(p.read_text())["events"]} for p in paths)
    rows = []
    for index, e in a.items():
        f = b.get(index)
        if not f or not e.get("video_moving_frames"):
            continue
        row = {"run_id": run_dir.name, "motion": e["motion"], "base_missing": bool(e.get("missing")), "arm_missing": bool(f.get("missing"))}
        if not row["base_missing"] and not row["arm_missing"]:
            if e.get("progress_error") is not None and f.get("progress_error") is not None:
                row["progress"] = f["progress_error"] - e["progress_error"]
            if e.get("lag_ms") is not None and f.get("lag_ms") is not None:
                row["abs_lag"] = abs(f["lag_ms"]) - abs(e["lag_ms"])
        rows.append(row)
    return rows


def effect(rows: list[dict[str, Any]], key: str, rng: random.Random, resamples: int) -> tuple[float | None, float | None, float | None, int]:
    by_run: dict[str, list[float]] = {}
    for r in rows:
        if r.get(key) is not None:
            by_run.setdefault(r["run_id"], []).append(r[key])
    values = [v for vs in by_run.values() for v in vs]
    if not values:
        return None, None, None, 0
    runs = list(by_run)
    medians = []
    for _ in range(resamples):
        sample = [v for run in (rng.choice(runs) for _ in runs) for v in by_run[run]]
        medians.append(fx.quantile(sample, 0.5))
    return fx.quantile(values, 0.5), fx.quantile(medians, 0.025), fx.quantile(medians, 0.975), len(values)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("runs", type=Path, nargs="+")
    parser.add_argument("--base", default="v1")
    parser.add_argument("--arm", default="v1m")
    parser.add_argument("--pool", default=",".join(TARGETED))
    parser.add_argument("--seed", type=int, default=47900)
    parser.add_argument("--resamples", type=int, default=10000)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    rows = [r for run in args.runs for r in paired(run, args.base, args.arm)]
    pool = set(args.pool.split(","))
    groups = [("pooled targeted", [r for r in rows if r["motion"] in pool])] + \
        [(m, [r for r in rows if r["motion"] == m]) for m in sorted({r["motion"] for r in rows})]
    out = []
    for name, group in groups:
        rng = random.Random(args.seed)
        line: dict[str, Any] = {"class": name, "events": len(group),
                                f"{args.base}_missed": sum(r["base_missing"] for r in group),
                                f"{args.arm}_missed": sum(r["arm_missing"] for r in group)}
        for key in ("progress", "abs_lag"):
            m, lo, hi, n = effect(group, key, rng, args.resamples)
            line[f"{key}_n"] = n
            line[f"{key}_effect"] = None if m is None else round(m, 4 if key == "progress" else 1)
            line[f"{key}_ci"] = None if lo is None else f"[{lo:+.4f}, {hi:+.4f}]" if key == "progress" else f"[{lo:+.0f}, {hi:+.0f}]"
        out.append(line)
    cols = list(out[0])
    print("| " + " | ".join(cols) + " |")
    print("|" + "---|" * len(cols))
    for line in out:
        print("| " + " | ".join("" if line[c] is None else str(line[c]) for c in cols) + " |")
    if args.out:
        with args.out.open("w", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=cols)
            writer.writeheader()
            writer.writerows(out)


if __name__ == "__main__":
    main()
