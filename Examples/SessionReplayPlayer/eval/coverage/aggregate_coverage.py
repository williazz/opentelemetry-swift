#!/usr/bin/env python3
"""Turns scored coverage runs into per-component fidelity, defects and a ranked defect list.

    python3 eval/coverage/aggregate_coverage.py <runs_root>... --out <dir> [--frequency frequency.csv]

Reads every <run>/eval/coverage-regions.csv under the roots, plus inventory.csv, supplement/*.csv and
excluded/*.csv beside this script. Rules are fixed in thesis.md (DEFECTS below), written before the
measured runs:

- A region variant (`component#variant` on one screen state) has a defect in a run when the
  run's medians cross that defect's threshold, and has it overall when at least half its runs do.
- A component's defect rate is the share of its variants that have it. Its grade is the worst
  defect with a rate of at least 0.5, or the worst with any rate when none reaches 0.5.
- Rank score = frequency share (apps using the component / apps with native code of its
  framework, from frequency.csv; 0.5 when unknown) × severity × defect rate.

Writes components.csv, defects.csv and inventory-coverage.csv to --out.
"""
from __future__ import annotations

import argparse
import csv
import glob
import json
import re
import statistics
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent


def f(v):
    try:
        return None if v in ("", None) else float(v)
    except ValueError:
        return None


def secure(region: str, component: str) -> bool:
    return component in ("SecureField",) or "secure" in region.lower()


# name, severity, test(row) -> bool | None (None: not applicable)
DEFECTS = [
    ("masking-leak", 5, lambda r: (f(r["plaintext"]) or 0) > 0 or (f(r["images"]) or 0) > 0
        if r["masking"] == "all" else ((f(r["plaintext"]) or 0) > 0 if secure(r["region"], r["component"]) else None)),
    ("missing", 4, lambda r: (f(r["present"]) or 0) < 0.05 and (f(r["ink_ratio"]) is None or f(r["ink_ratio"]) < 0.25)
        if r["masking"] != "all" else None),
    ("placeholder", 3, lambda r: (f(r["placeholder_share"]) or 0) >= 0.5 if r["masking"] != "all" else None),
    ("text", 3, lambda r: f(r["text_recall"]) < 0.8 if f(r["text_recall"]) is not None and r["masking"] != "all" else None),
    ("position", 2, lambda r: f(r["pos_err_pt"]) > 4 if f(r["pos_err_pt"]) is not None and r["masking"] != "all" else None),
    ("size", 2, lambda r: not (0.67 <= f(r["size_ratio"]) <= 1.5) if f(r["size_ratio"]) is not None and r["masking"] != "all" else None),
    ("animation", 2, lambda r: f(r["motion_replay"]) < 0.5 * f(r["motion_rec"])
        if f(r["motion_rec"]) is not None and f(r["motion_rec"]) >= 0.3 and f(r["motion_replay"]) is not None and r["masking"] != "all" else None),
    ("colour", 1, lambda r: f(r["color_de"]) > 15 if f(r["color_de"]) is not None and r["masking"] != "all" else None),
    ("appearance", 1, lambda r: f(r["pixel_diff"]) > 0.2 if f(r["pixel_diff"]) is not None and r["masking"] != "all" else None),
]
SEVERITY = {name: sev for name, sev, _ in DEFECTS}
GRADE = {5: "F", 4: "D", 3: "D", 2: "C", 1: "B", 0: "A"}
METRICS = ["pixel_diff", "present", "ink_ratio", "pos_err_pt", "size_ratio", "fg_iou", "color_de", "ssim", "text_recall",
           "motion_rec", "motion_replay"]


def base_name(component: str) -> str:
    return component.split("(", 1)[0]


def load_inventory():
    rows = list(csv.DictReader(open(HERE / "inventory.csv")))
    for path in sorted(glob.glob(str(HERE / "supplement" / "*.csv"))):
        rows += list(csv.DictReader(open(path)))
    excluded = {}
    for path in sorted(glob.glob(str(HERE / "excluded" / "*.csv"))):
        for r in csv.DictReader(open(path)):
            excluded[base_name(r["component"])] = r.get("reason", "")
    return rows, excluded


def load_frequency(path: Path | None):
    if not path or not path.exists():
        return {}
    return {base_name(r["component"]): r for r in csv.DictReader(open(path))}


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("roots", nargs="+", type=Path)
    p.add_argument("--out", type=Path, required=True)
    p.add_argument("--frequency", type=Path, default=HERE / "frequency.csv")
    a = p.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)

    region_rows = []
    for root in a.roots:
        for path in sorted(root.glob("*/eval/coverage-regions.csv")):
            region_rows += list(csv.DictReader(open(path)))
    # variant key: screen, state, region; content arm and private arm kept apart
    variants = defaultdict(list)
    for r in region_rows:
        arm = "private" if r["masking"] == "all" else "content"
        variants[(base_name(r["component"]), r["screen"], r["state"], r["region"], arm)].append(r)

    comp = defaultdict(lambda: {"variants": 0, "runs": set(), "defects": defaultdict(lambda: [0, 0]), "metrics": defaultdict(list),
                                "examples": defaultdict(list)})
    for (component, screen, state, region, arm), rows in variants.items():
        c = comp[component]
        c["variants"] += 1
        c["runs"].update(r["run_id"] for r in rows)
        if arm == "content":
            for m in METRICS:
                vals = [f(r[m]) for r in rows if f(r[m]) is not None]
                if vals:
                    c["metrics"][m].append(statistics.median(vals))
        for name, _, test in DEFECTS:
            results = [test(r) for r in rows]
            results = [x for x in results if x is not None]
            if not results:
                continue
            hit = sum(results) >= len(results) / 2
            c["defects"][name][1] += 1
            if hit:
                c["defects"][name][0] += 1
                c["examples"][name].append({"screen": screen, "state": state, "region": region, "runs": len(results),
                                            "hits": sum(results),
                                            "pixel_diff": statistics.median([f(r["pixel_diff"]) for r in rows if f(r["pixel_diff"]) is not None] or [0])})

    inventory, excluded = load_inventory()
    frequency = load_frequency(a.frequency)
    by_base = defaultdict(list)
    for r in inventory:
        by_base[base_name(r["component"])].append(r)

    comp_rows, defect_rows = [], []
    for component, c in sorted(comp.items()):
        inv = by_base.get(component, [{}])[0]
        freq = frequency.get(component, {})
        share = f(freq.get("share")) if freq else None
        rates = {name: (hit / total if total else 0.0) for name, (hit, total) in c["defects"].items()}
        majority = [n for n, rate in rates.items() if rate >= 0.5]
        present = majority or [n for n, rate in rates.items() if rate > 0]
        worst = max(present, key=lambda n: SEVERITY[n], default=None)
        grade = GRADE[SEVERITY[worst]] if worst else "A"
        row = {"component": component, "framework": inv.get("framework", ""), "category": inv.get("category", ""),
               "family": inv.get("family", ""), "ios": inv.get("ios", ""), "variants": c["variants"], "runs": len(c["runs"]),
               "grade": grade, "worst_defect": worst or "", "defects": ";".join(f"{n}:{rates[n]:.2f}" for n in sorted(rates, key=lambda n: -SEVERITY[n]) if rates[n] > 0),
               "frequency_share": "" if share is None else round(share, 3), "apps_using": freq.get("apps_using", "")}
        for m in METRICS:
            vals = c["metrics"].get(m)
            row[m] = round(statistics.median(vals), 4) if vals else ""
        comp_rows.append(row)
        for name, rate in rates.items():
            if rate <= 0:
                continue
            ex = sorted(c["examples"][name], key=lambda e: -e["pixel_diff"])
            defect_rows.append({"component": component, "framework": row["framework"], "family": row["family"], "defect": name,
                                "severity": SEVERITY[name], "rate": round(rate, 3), "variants": c["defects"][name][1],
                                "frequency_share": row["frequency_share"],
                                "score": round((share if share is not None else 0.5) * SEVERITY[name] * rate, 4),
                                "example": json.dumps(ex[0]) if ex else ""})
    defect_rows.sort(key=lambda d: (-d["score"], -d["severity"], d["component"]))
    for i, d in enumerate(defect_rows, 1):
        d["rank"] = i

    def write(name, rows):
        if not rows:
            return
        with open(a.out / name, "w", newline="") as fh:
            w = csv.DictWriter(fh, fieldnames=list(rows[0]))
            w.writeheader()
            w.writerows(rows)

    write("components.csv", comp_rows)
    write("defects.csv", defect_rows)
    measured = {r["component"]: r for r in comp_rows}
    inv_rows = []
    seen = set()
    for r in inventory:
        b = base_name(r["component"])
        if (b, r["framework"]) in seen:
            continue
        seen.add((b, r["framework"]))
        m = measured.get(b)
        inv_rows.append({"component": b, "framework": r["framework"], "category": r["category"], "family": r["family"],
                         "ios": r["ios"], "covered": "yes" if m else ("excluded: " + excluded[b] if b in excluded else "no"),
                         "grade": m["grade"] if m else "", "pixel_diff": m["pixel_diff"] if m else "",
                         "defect": m["worst_defect"] if m else "", "doc": r["doc"]})
    write("inventory-coverage.csv", inv_rows)
    print(f"{len(region_rows)} region rows, {len(variants)} variants, {len(comp_rows)} components, {len(defect_rows)} defects")


if __name__ == "__main__":
    main()
