#!/usr/bin/env python3
"""Font-independent replay lag: how far the replay trails the recording around each touch.

    python eval/transition_lag.py <run dir> [--fps 30]

Needs motion_score.py --viewer v1 to have run, and reuses its frame caches. For each touch the
recording and replay both saw (summary.json's alignment.touches.pairs_ms), over the window from the
touch to WINDOW_MS after it, finds the shift d in [MIN_SHIFT_MS, MAX_SHIFT_MS], in whole 30 fps
samples, that minimises the mean absolute RGB difference between the replay at t and the recording
at t - d, both downscaled to a fifth of the point size below the status bar. Positive d means the
replay trails. A touch counts only if the recording changed in at least MIN_VIDEO_CHANGES samples
of its window. Writes eval/transition-lag.json with each touch's shift and the run's p50.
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

WINDOW_MS: float = 2500.0
MIN_SHIFT_MS: float = -1000.0
MAX_SHIFT_MS: float = 1500.0
MIN_VIDEO_CHANGES: int = 3
DOWNSCALE: int = 5


def small(image_bgr: np.ndarray, geo: Geometry) -> np.ndarray:
    rgb = to_points_rgb(image_bgr, geo)[geo.top_px_1x:]
    return cv2.resize(rgb, (rgb.shape[1] // DOWNSCALE, rgb.shape[0] // DOWNSCALE), interpolation=cv2.INTER_AREA).astype(np.int16)


def transition_lag(run_dir: Path, fps: float, screens: Path) -> dict[str, Any]:
    summary: dict[str, Any] = json.loads((run_dir / "eval" / "summary.json").read_text())
    start = summary["alignment"]["aligned_video_start_epoch_ms"]
    first_ms, last_ms = summary["replay"]["span_ms"]
    vp = summary["viewport"]
    ignore_top = float(json.loads(screens.read_text()).get("ignore_top_pt", 0))
    samples, _, _, info = read_video_samples(run_dir / "recording.mp4", run_dir / "eval" / "cache" / f"motion-video-{fps:g}",
                                             fps, ignore_top, (vp["width"], vp["height"]))
    geo = Geometry(vp["width"], vp["height"], vp["scale"], info["width"], info["height"], ignore_top)
    samples = [s for s in samples if first_ms <= start + s.pts_ms <= last_ms]
    times = [start + s.pts_ms for s in samples]
    frames_dir = run_dir / "eval" / "cache" / f"motion-replay-v1-{fps:g}"
    index = sorted((f for f in json.loads((frames_dir / "frames.json").read_text())["frames"] if f.get("file")),
                   key=lambda f: f["timeMs"])
    frame_times = [f["timeMs"] for f in index]
    replay_files = [str(frames_dir / index[max(0, bisect.bisect_right(frame_times, t) - 1)]["file"]) for t in times]
    video = [small(cv2.imread(s.path), geo) for s in samples]
    loaded: dict[str, np.ndarray] = {}
    replay = [loaded.setdefault(f, small(cv2.imread(f), geo)) for f in replay_files]
    with (run_dir / "eval" / "motion-v1.csv").open() as f:
        changed_at = {round(float(r["app_ms"])): r["video_changed"] == "1" for r in csv.DictReader(f)}
    video_changed = [changed_at.get(round(t), False) for t in times]

    step_ms = 1000.0 / fps
    shifts = range(int(np.ceil(MIN_SHIFT_MS / step_ms)), int(np.floor(MAX_SHIFT_MS / step_ms)) + 1)
    touches = []
    for touch_ms, _ in summary["alignment"]["touches"]["pairs_ms"]:
        lo = bisect.bisect_left(times, touch_ms)
        hi = bisect.bisect_right(times, touch_ms + WINDOW_MS)
        changes = sum(video_changed[lo:hi])
        if hi - lo < 2 or changes < MIN_VIDEO_CHANGES:
            touches.append({"touch_ms": touch_ms, "video_changes": changes, "shift_ms": None})
            continue
        costs = {}
        for k in shifts:
            pairs = [(i, i - k) for i in range(lo, hi) if 0 <= i - k < len(video)]
            if len(pairs) >= (hi - lo) // 2:
                costs[k] = float(np.mean([np.abs(replay[i] - video[j]).mean() for i, j in pairs]))
        best = min(costs, key=costs.get)
        touches.append({"touch_ms": touch_ms, "video_changes": changes, "shift_ms": round(best * step_ms, 1),
                        "cost_best": round(costs[best], 3), "cost_zero": round(costs.get(0, float("nan")), 3)})
    measured = [t["shift_ms"] for t in touches if t["shift_ms"] is not None]
    result = {"run_id": summary.get("run_id"), "arm": summary.get("arm"), "touches": touches, "n": len(measured),
              "p50_ms": statistics.median(measured) if measured else None}
    (run_dir / "eval" / "transition-lag.json").write_text(json.dumps(result, indent=1) + "\n")
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--fps", type=float, default=30.0)
    parser.add_argument("--screens", type=Path, required=True)
    args = parser.parse_args()
    result = transition_lag(args.run_dir, args.fps, args.screens)
    print(json.dumps({k: v for k, v in result.items() if k != "touches"}))


if __name__ == "__main__":
    main()
