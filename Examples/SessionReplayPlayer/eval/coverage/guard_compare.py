"""Guard comparison for one app in a replay fix round, by the amended guard rule (REV-7480).

    python3 eval/coverage/guard_compare.py --table <app>.csv --runs <round>/<app> [--seed 49686] [--out out.json]

--table is the round's per-run table (run_id, arm, ok, lag_p50_ms, mt_ms_per_min, bytes_per_min, ...);
--runs holds each run's directory with eval/frames.csv (score_run.py) and eval/motion-v1-*.csv
(motion_score.py --viewer v1).

- Exclusion: a run whose recording never leaves the launch screen (fewer than 2 distinct known
  video screen labels, or known labels on under 30 % of frames.csv samples) is dropped from its arm.
  Losses are reported per arm.
- Pixel diff, per screen: each 30 fps motion sample takes the video label of the nearest frames.csv
  sample within 250 ms on the video's own clock (pts); `unknown` is dropped. A sample whose frames.csv
  row shows a software keyboard (video_keyboard) is labelled `<screen>+keyboard` (amendment 3). A run's value for a screen is its median sample pixel
  diff there. For each screen seen in at least 3 kept runs of each arm, the screen effect is the
  median over new runs minus the median over base runs; the app effect is the median of the screen
  effects.
- Named screens (--screen, amendment 4): that screen's effect alone, new median minus base median
  over the kept runs that reach it, with the same bootstrap.
- lag p50, main-thread ms per minute, bytes per minute: per-run values, new median minus base median.
- CIs: 95 % percentile bootstrap, 10,000 resamples of runs with replacement within each arm, every
  statistic recomputed from the resampled runs.
"""

import argparse
import bisect
import csv
import glob
import json
import random
import statistics
from pathlib import Path

MIN_RUNS_PER_SCREEN = 3
MIN_KNOWN_LABELS = 2
MIN_KNOWN_SHARE = 0.3
LABEL_WINDOW_MS = 250.0
COST_KEYS = ("lag_p50_ms", "mt_ms_per_min", "bytes_per_min")


def run_screens(run_dir: Path) -> tuple[dict[str, float], list[str], float]:
    labels: list[tuple[float, str, bool]] = []
    with open(run_dir / "eval" / "frames.csv") as f:
        for row in csv.DictReader(f):
            if row.get("video_pts_ms"):
                labels.append((float(row["video_pts_ms"]), row.get("video_label") or "unknown",
                               row.get("video_keyboard") == "1"))
    labels.sort()
    known = [label for _, label, _ in labels if label != "unknown"]
    share = len(known) / len(labels) if labels else 0.0
    times = [t for t, _, _ in labels]
    motion = sorted(glob.glob(str(run_dir / "eval" / "motion-v1-*.csv")))
    per: dict[str, list[float]] = {}
    if motion and labels:
        with open(motion[-1]) as f:
            for row in csv.DictReader(f):
                if not row.get("pixel_diff") or not row.get("pts_ms"):
                    continue
                t = float(row["pts_ms"])
                i = bisect.bisect_left(times, t)
                best = min((j for j in (i - 1, i) if 0 <= j < len(times)), key=lambda j: abs(times[j] - t))
                _, label, keyboard = labels[best]
                if abs(times[best] - t) > LABEL_WINDOW_MS or label == "unknown":
                    continue
                per.setdefault(f"{label}+keyboard" if keyboard else label, []).append(float(row["pixel_diff"]))
    return {s: statistics.median(v) for s, v in per.items()}, sorted(set(known)), share


def per_screen_effect(base: list[dict[str, float]], new: list[dict[str, float]]) -> float | None:
    screens = {s for r in base for s in r} & {s for r in new for s in r}
    effects = []
    for s in sorted(screens):
        b = [r[s] for r in base if s in r]
        n = [r[s] for r in new if s in r]
        if len(b) >= MIN_RUNS_PER_SCREEN and len(n) >= MIN_RUNS_PER_SCREEN:
            effects.append(statistics.median(n) - statistics.median(b))
    return statistics.median(effects) if effects else None


def median_effect(base: list[float], new: list[float]) -> float | None:
    if not base or not new:
        return None
    return statistics.median(new) - statistics.median(base)


def screen_effect(base: list[dict[str, float]], new: list[dict[str, float]], screen: str) -> float | None:
    b = [r[screen] for r in base if screen in r]
    n = [r[screen] for r in new if screen in r]
    if len(b) < MIN_RUNS_PER_SCREEN or len(n) < MIN_RUNS_PER_SCREEN:
        return None
    return statistics.median(n) - statistics.median(b)


def effects(base: list[dict], new: list[dict], screens: tuple[str, ...] = ()) -> dict[str, float | None]:
    out = {"pixel_diff_per_screen": per_screen_effect([r["screens"] for r in base], [r["screens"] for r in new])}
    for s in screens:
        out[f"pixel_diff_screen:{s}"] = screen_effect([r["screens"] for r in base], [r["screens"] for r in new], s)
    for k in COST_KEYS:
        out[k] = median_effect([r[k] for r in base if k in r], [r[k] for r in new if k in r])
    return out


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--table", type=Path, required=True)
    p.add_argument("--runs", type=Path, required=True)
    p.add_argument("--base", default="base")
    p.add_argument("--new", default="new")
    p.add_argument("--seed", type=int, default=49686)
    p.add_argument("--out", type=Path)
    p.add_argument("--screen", action="append", default=[], help="also report this screen's own effect and CI")
    a = p.parse_args()
    screens = tuple(a.screen)

    runs: dict[str, list[dict]] = {a.base: [], a.new: []}
    excluded: dict[str, list[str]] = {a.base: [], a.new: []}
    with open(a.table) as f:
        for row in csv.DictReader(f):
            if row["arm"] not in runs or row.get("ok") not in ("1", "True", "true"):
                continue
            run_screen_values, known, share = run_screens(a.runs / row["run_id"])
            if len(known) < MIN_KNOWN_LABELS or share < MIN_KNOWN_SHARE:
                excluded[row["arm"]].append(row["run_id"])
                continue
            runs[row["arm"]].append({"run_id": row["run_id"], "screens": run_screen_values,
                                     **{k: float(row[k]) for k in COST_KEYS if row.get(k)}})

    base, new = runs[a.base], runs[a.new]
    point = effects(base, new, screens)
    rng = random.Random(a.seed)
    samples: dict[str, list[float]] = {k: [] for k in point}
    for _ in range(10_000):
        for k, v in effects([rng.choice(base) for _ in base], [rng.choice(new) for _ in new], screens).items():
            if v is not None:
                samples[k].append(v)
    result = {"n": {a.base: len(base), a.new: len(new)}, "excluded": excluded,
              "base_median": {k: statistics.median([r[k] for r in base if k in r]) if any(k in r for r in base) else None
                              for k in COST_KEYS},
              "effects": {}}
    for k, v in point.items():
        xs = sorted(samples[k])
        result["effects"][k] = {"effect": v, "ci95": [xs[int(0.025 * len(xs))], xs[int(0.975 * len(xs)) - 1]] if xs else None}
    text = json.dumps(result, indent=1)
    if a.out:
        a.out.write_text(text + "\n")
    print(text)


if __name__ == "__main__":
    main()
