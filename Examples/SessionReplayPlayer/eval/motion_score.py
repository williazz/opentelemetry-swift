"""Scores how closely a replay follows its recording in motion, at a high sample rate.

    python eval/motion_score.py <run_dir> [--viewer step|compose|v1|frames] [--v1-bin f] [--frames-dir d] [--fps 30]

Run score_run.py first: this reads its alignment from eval/summary.json. The recording is sampled
at --fps; the replay is rendered at the same app-clock times by render.js, stepping between records
(step) or playing declared animations and scroll samples forward (compose), or by the
otel-session-replay viewer's renderAt through its CLI (v1, --v1-bin pointing at
packages/core/bin/otel-session-replay.mjs). --viewer frames scores
PNGs another viewer rendered, listed in <frames-dir>/frames.json as {frames: [{timeMs, file}]};
each sample takes the latest frame at or before its time.

A sample is in motion when the recording changed within the last 100 ms. Writes
eval/motion-<viewer>.json and eval/motion-<viewer>.csv.
"""
from __future__ import annotations

import argparse
import bisect
import csv
import hashlib
import json
import subprocess
from pathlib import Path
from typing import Any

import cv2
import numpy as np
from skimage.metrics import structural_similarity

import fidelity as fx
from score_run import (CHANGE_PIXEL_DELTA, CHANGE_PIXEL_SHARE, PLAYER_DIR, Geometry, edge_map, read_video_samples,
                       run_node, to_points_gray)

MOTION_WINDOW_MS: float = 100.0
SHIFT_SEARCH_PT: float = 60.0


def changed(a: np.ndarray, b: np.ndarray) -> bool:
    small_a = cv2.resize(a, (96, max(1, 96 * a.shape[0] // a.shape[1])), interpolation=cv2.INTER_AREA)
    small_b = cv2.resize(b, (96, max(1, 96 * b.shape[0] // b.shape[1])), interpolation=cv2.INTER_AREA)
    return float((cv2.absdiff(small_a, small_b) > CHANGE_PIXEL_DELTA).mean()) > CHANGE_PIXEL_SHARE


def shift_error_pt(video_edges: np.ndarray, replay_edges: np.ndarray) -> float | None:
    """The translation that best maps the replay's edges onto the recording's, in points."""
    (dx, dy), response = cv2.phaseCorrelate(replay_edges.astype(np.float64), video_edges.astype(np.float64))
    if response < 0.05:
        return None
    magnitude = float(np.hypot(dx, dy))
    return magnitude if magnitude <= SHIFT_SEARCH_PT else None


def p50(values: list[float]) -> float | None:
    clean = [v for v in values if v is not None and not np.isnan(v)]
    return round(fx.quantile(clean, 0.5), 4) if clean else None


def score(run_dir: Path, viewer: str, fps: float, frames_dir: Path | None, screens_path: Path,
          v1_bin: Path | None = None) -> dict[str, Any]:
    summary = json.loads((run_dir / "eval" / "summary.json").read_text())
    if summary.get("status") != "ok":
        raise SystemExit(f"{run_dir}: score_run.py status is {summary.get('status')}")
    start = summary["alignment"]["aligned_video_start_epoch_ms"]
    first_ms, last_ms = summary["replay"]["span_ms"]
    vp = summary["viewport"]
    ignore_top = float(json.loads(screens_path.read_text()).get("ignore_top_pt", 0))
    cache = run_dir / "eval" / "cache" / f"motion-video-{fps:g}"
    cache.mkdir(parents=True, exist_ok=True)
    samples, _, _, info = read_video_samples(run_dir / "recording.mp4", cache, fps, ignore_top, (vp["width"], vp["height"]))
    geo = Geometry(vp["width"], vp["height"], vp["scale"], info["width"], info["height"], ignore_top)
    samples = [s for s in samples if first_ms <= start + s.pts_ms <= last_ms]
    times = [start + s.pts_ms for s in samples]

    if viewer == "v1":
        if v1_bin is None:
            raise SystemExit("--viewer v1 needs --v1-bin")
        frames_dir = run_dir / "eval" / "cache" / f"motion-replay-v1-{fps:g}"
        frames_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run(["node", str(v1_bin), "render", str(run_dir / "logs.jsonl"), "--output", str(frames_dir),
                        "--at", ",".join(str(round(t)) for t in times), "--session", summary["session_id"], "--no-touches"],
                       check=True, stdout=subprocess.DEVNULL)
    if viewer in ("frames", "v1"):
        if frames_dir is None:
            raise SystemExit("--viewer frames needs --frames-dir")
        index = json.loads((frames_dir / "frames.json").read_text())["frames"]
        index = sorted((f for f in index if f.get("file")), key=lambda f: f["timeMs"])
        frame_times = [f["timeMs"] for f in index]
        replay_paths = []
        for t in times:
            i = bisect.bisect_right(frame_times, t) - 1
            replay_paths.append(str(frames_dir / index[max(0, i)]["file"]))
    else:
        renders = run_dir / "eval" / "cache" / f"motion-replay-{viewer}-{fps:g}"
        renders.mkdir(parents=True, exist_ok=True)
        times_path = renders / "times.json"
        times_path.write_text(json.dumps(times))
        args = [str(PLAYER_DIR / "render.js"), str(run_dir / "logs.jsonl"), str(renders), "--at-file", str(times_path),
                "--no-touches", "--session", summary["session_id"]]
        run_node(args + (["--step"] if viewer == "step" else []))
        rendered = json.loads((renders / "frames.json").read_text())["frames"]
        replay_paths = [str(renders / f["file"]) if f["file"] else None for f in rendered]

    top = geo.top_px_1x
    rows: list[dict[str, Any]] = []
    last_change_ms = -1e18
    previous_video: np.ndarray | None = None
    previous_replay_hash: str | None = None
    for sample, t, replay_path in zip(samples, times, replay_paths):
        if replay_path is None:
            continue
        video = to_points_gray(cv2.imread(sample.path), geo)
        replay = to_points_gray(cv2.imread(replay_path), geo)
        video_changed = previous_video is not None and changed(video[top:], previous_video[top:])
        if video_changed:
            last_change_ms = sample.pts_ms
        replay_hash = hashlib.sha1(replay[top:].tobytes()).hexdigest()
        video_edges = edge_map(video[top:], 1.5)
        replay_edges = edge_map(replay[top:], 1.5)
        in_motion = sample.pts_ms - last_change_ms <= MOTION_WINDOW_MS
        rows.append({
            "pts_ms": round(sample.pts_ms, 1), "app_ms": round(t), "motion": int(in_motion),
            "video_changed": int(video_changed),
            "replay_changed": int(previous_replay_hash is not None and replay_hash != previous_replay_hash),
            "ssim_edges": round(float(structural_similarity(video_edges, replay_edges, data_range=1.0)), 4),
            "shift_pt": None if not in_motion else shift_error_pt(video_edges, replay_edges),
        })
        previous_video, previous_replay_hash = video, replay_hash

    motion = [r for r in rows if r["motion"]]
    still = [r for r in rows if not r["motion"]]
    motion_seconds = len(motion) / fps
    result = {
        "run_id": summary.get("run_id"), "arm": summary.get("arm"), "viewer": viewer, "fps": fps,
        "samples": len(rows), "motion_samples": len(motion),
        "ssim_edges_motion": p50([r["ssim_edges"] for r in motion]),
        "ssim_edges_still": p50([r["ssim_edges"] for r in still]),
        "ssim_edges_all": p50([r["ssim_edges"] for r in rows]),
        "shift_pt_motion": p50([r["shift_pt"] for r in motion]),
        "replay_changes_per_s_motion": round(sum(r["replay_changed"] for r in motion) / motion_seconds, 3) if motion else None,
        "video_changes_per_s_motion": round(sum(r["video_changed"] for r in motion) / motion_seconds, 3) if motion else None,
    }
    out = run_dir / "eval"
    (out / f"motion-{viewer}.json").write_text(json.dumps(result, indent=1) + "\n")
    with (out / f"motion-{viewer}.csv").open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()) if rows else ["pts_ms"])
        writer.writeheader()
        writer.writerows(rows)
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--viewer", choices=["step", "compose", "v1", "frames"], default="compose")
    parser.add_argument("--v1-bin", type=Path)
    parser.add_argument("--frames-dir", type=Path)
    parser.add_argument("--fps", type=float, default=30.0)
    parser.add_argument("--screens", type=Path, default=Path(__file__).resolve().parent / "screens.json")
    args = parser.parse_args()
    result = score(args.run_dir, args.viewer, args.fps, args.frames_dir, args.screens, args.v1_bin)
    print(json.dumps(result))


if __name__ == "__main__":
    main()
