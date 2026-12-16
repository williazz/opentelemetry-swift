#!/usr/bin/env python3
"""Replay lag on changes no touch announces: how far the replay trails the recording when the screen
changes on its own, such as content arriving from the network or text typed on the keyboard.

    python eval/untouched_lag.py <run dir> --screens <screens.json> [--label v1] [--fps 30]

Needs motion_score.py --viewer v1 to have run with the same label, and reuses its frame caches. An onset is the first recording sample marked changed in
motion-<label>.csv after at least STILL_MS of unchanged samples, at least QUIET_MS after the last
touch, with no touch before the end of its window. For each onset, over the replay from PRE_MS
before it to WINDOW_MS after it, finds the shift d in [MIN_SHIFT_MS, MAX_SHIFT_MS], in whole
samples, that minimises the mean absolute RGB difference between the replay at t and the recording
at t - d, both downscaled to a fifth of the point size below the status bar. Positive d means the
replay trails. Writes eval/untouched-lag-<label>.json with each onset's shift and the run's p50.
"""

from __future__ import annotations

import argparse
import bisect
import csv
import json
import statistics
from pathlib import Path
from typing import Any

import cv2
import numpy as np

from motion_score import to_points_rgb
from score_run import Geometry, read_video_samples

STILL_MS: float = 300.0
QUIET_MS: float = 1000.0
PRE_MS: float = 300.0
WINDOW_MS: float = 2000.0
MIN_SHIFT_MS: float = -500.0
MAX_SHIFT_MS: float = 1500.0
DOWNSCALE: int = 5


def small(image_bgr: np.ndarray, geo: Geometry) -> np.ndarray:
    rgb = to_points_rgb(image_bgr, geo)[geo.top_px_1x:]
    return cv2.resize(rgb, (rgb.shape[1] // DOWNSCALE, rgb.shape[0] // DOWNSCALE), interpolation=cv2.INTER_AREA).astype(np.int16)


def untouched_lag(run_dir: Path, fps: float, screens: Path, label: str) -> dict[str, Any]:
    summary: dict[str, Any] = json.loads((run_dir / "eval" / "summary.json").read_text())
    start: float = summary["alignment"]["aligned_video_start_epoch_ms"]
    first_ms, last_ms = summary["replay"]["span_ms"]
    vp: dict[str, Any] = summary["viewport"]
    ignore_top = float(json.loads(screens.read_text()).get("ignore_top_pt", 0))
    samples, _, _, info = read_video_samples(run_dir / "recording.mp4", run_dir / "eval" / "cache" / f"motion-video-{fps:g}",
                                             fps, ignore_top, (vp["width"], vp["height"]))
    geo = Geometry(vp["width"], vp["height"], vp["scale"], info["width"], info["height"], ignore_top)
    samples = [s for s in samples if first_ms <= start + s.pts_ms <= last_ms]
    times: list[float] = [start + s.pts_ms for s in samples]
    frames_dir = run_dir / "eval" / "cache" / f"motion-replay-{label}-{fps:g}"
    index = sorted((f for f in json.loads((frames_dir / "frames.json").read_text())["frames"] if f.get("file")),
                   key=lambda f: f["timeMs"])
    frame_times = [f["timeMs"] for f in index]
    replay_files = [str(frames_dir / index[max(0, bisect.bisect_right(frame_times, t) - 1)]["file"]) for t in times]
    video = [small(cv2.imread(s.path), geo) for s in samples]
    loaded: dict[str, np.ndarray] = {}
    replay = [loaded.setdefault(f, small(cv2.imread(f), geo)) for f in replay_files]
    with (run_dir / "eval" / f"motion-{label}.csv").open() as f:
        changed_at = {round(float(r["app_ms"])): r["video_changed"] == "1" for r in csv.DictReader(f)}
    video_changed = [changed_at.get(round(t), False) for t in times]
    touches = sorted(t for t, _ in summary["alignment"]["touches"]["pairs_ms"])

    step_ms = 1000.0 / fps
    shifts = range(int(np.ceil(MIN_SHIFT_MS / step_ms)), int(np.floor(MAX_SHIFT_MS / step_ms)) + 1)
    onsets: list[dict[str, Any]] = []
    still_since: float | None = times[0] if times else None
    for i, t in enumerate(times):
        if not video_changed[i]:
            if still_since is None:
                still_since = t
            continue
        was_still = still_since is not None and t - still_since >= STILL_MS
        still_since = None
        if not was_still:
            continue
        k = bisect.bisect_right(touches, t)
        if k and t - touches[k - 1] < QUIET_MS:
            continue
        if k < len(touches) and touches[k] < t + WINDOW_MS:
            continue
        lo = bisect.bisect_left(times, t - PRE_MS)
        hi = bisect.bisect_right(times, t + WINDOW_MS)
        costs: dict[int, float] = {}
        for s in shifts:
            pairs = [(a, a - s) for a in range(lo, hi) if 0 <= a - s < len(video)]
            if len(pairs) >= (hi - lo) // 2:
                costs[s] = float(np.mean([np.abs(replay[a] - video[b]).mean() for a, b in pairs]))
        if not costs:
            continue
        best = min(costs, key=costs.get)
        onsets.append({"onset_ms": t, "shift_ms": round(best * step_ms, 1), "cost_best": round(costs[best], 3),
                       "cost_zero": round(costs.get(0, float("nan")), 3)})
    measured = [o["shift_ms"] for o in onsets]
    result = {"run_id": summary.get("run_id"), "arm": summary.get("arm"), "label": label, "onsets": onsets,
              "n": len(measured), "p50_ms": statistics.median(measured) if measured else None}
    (run_dir / "eval" / f"untouched-lag-{label}.json").write_text(json.dumps(result, indent=1) + "\n")
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--fps", type=float, default=30.0)
    parser.add_argument("--screens", type=Path, required=True)
    parser.add_argument("--label", default="v1")
    args = parser.parse_args()
    result = untouched_lag(args.run_dir, args.fps, args.screens, args.label)
    print(json.dumps({k: v for k, v in result.items() if k != "onsets"}))


if __name__ == "__main__":
    main()
