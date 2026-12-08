"""Scores how closely a replay follows its recording in motion, at a high sample rate.

    python eval/motion_score.py <run_dir> [--viewer step|compose|v1|frames ...] [--v1-bin f] [--frames-dir d] [--fps 30]

Run score_run.py first: this reads its alignment from eval/summary.json. The recording is sampled
at --fps; the replay is rendered at the same app-clock times by render.js, stepping between records
(step) or playing declared animations and scroll samples forward (compose), or by the
otel-session-replay viewer's renderAt through its CLI (v1, --v1-bin pointing at
packages/core/bin/otel-session-replay.mjs). --viewer frames scores
PNGs another viewer rendered, listed in <frames-dir>/frames.json as {frames: [{timeMs, file}]};
each sample takes the latest frame at or before its time.

A sample is in motion when the recording changed within the last 100 ms. Each sample is scored
at viewport points with the status bar left out: edge SSIM, and pixel differences (pixel_diff.py):
the share of pixels pixelmatch counts as different and the mean absolute RGB error, over the frame
and over the union of the replay's wireframe boxes (`_boxes`). The boxes are the visible rects of the
latest record's wireframes at the sample time, leaving out those covering half the viewport or more,
which are backgrounds. Every 15th sample that follows 500 ms without a recording change also
scores the words Tesseract reads inside the web views' bounding box: the share of the recording's
words the replay shows (text_recall_web) and of the replay's words the recording shows
(text_precision_web). Writes eval/motion-<viewer>.json and eval/motion-<viewer>.csv.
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
import pytesseract
from skimage.metrics import structural_similarity

import fidelity as fx
import pixel_diff
from score_run import (CHANGE_PIXEL_DELTA, CHANGE_PIXEL_SHARE, OCR_CONFIG, OCR_MIN_CONFIDENCE, OCR_PX_PER_PT, PLAYER_DIR,
                       Geometry, edge_map, read_video_samples, run_node, to_points_gray)

MOTION_WINDOW_MS: float = 100.0
BACKGROUND_SHARE: float = 0.5
PIXEL_METRICS: tuple[str, ...] = ("pixel_diff", "mae_rgb", "pixel_diff_boxes", "mae_rgb_boxes", "pixel_diff_web",
                                  "pixel_diff_native")
SHIFT_SEARCH_PT: float = 60.0
TEXT_EVERY_SAMPLES: int = 15
TEXT_STILL_MS: float = 500.0
OCR_TIMEOUT_S: float = 30.0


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


def to_points_rgb(image_bgr: np.ndarray, geo: Geometry) -> np.ndarray:
    rgb = cv2.cvtColor(image_bgr, cv2.COLOR_BGR2RGB)
    if rgb.shape[1] == geo.points_size[0] and rgb.shape[0] == geo.points_size[1]:
        return rgb
    return cv2.resize(rgb, geo.points_size, interpolation=cv2.INTER_AREA)


def box_regions(run_dir: Path, session_id: str, times: list[float], geo: Geometry, cache: Path) -> list[np.ndarray]:
    """For each time, the union of the latest record's foreground wireframe rects, below the status bar."""
    path = cache / "boxes.json"
    if not path.exists():
        run_node([str(Path(__file__).resolve().parent / "wireframes.js"), str(run_dir / "logs.jsonl"),
                  "--at", ",".join(str(round(t)) for t in times), "--session", session_id, "--out", str(path)])
    frames = json.loads(path.read_text())["frames"]
    w, h = geo.points_size
    limit = BACKGROUND_SHARE * w * h
    regions = []
    for frame in frames:
        region = np.zeros((h, w), dtype=bool)
        for wf in frame.get("wireframes", []):
            vis = wf.get("vis")
            if vis and vis[2] * vis[3] < limit:
                x0, y0 = max(0, int(vis[0])), max(0, int(vis[1]))
                region[y0:int(np.ceil(vis[1] + vis[3])), x0:int(np.ceil(vis[0] + vis[2]))] = True
        regions.append(region[geo.top_px_1x:])
    return regions


def web_regions(cache: Path, geo: Geometry) -> list[np.ndarray]:
    """For each time, the visible rects of the web view placeholders, below the status bar; read after box_regions."""
    frames = json.loads((cache / "boxes.json").read_text())["frames"]
    w, h = geo.points_size
    regions = []
    for frame in frames:
        region = np.zeros((h, w), dtype=bool)
        for wf in frame.get("wireframes", []):
            vis = wf.get("vis")
            if vis and wf.get("k") == "p" and wf.get("lb") == "web":
                x0, y0 = max(0, int(vis[0])), max(0, int(vis[1]))
                region[y0:int(np.ceil(vis[1] + vis[3])), x0:int(np.ceil(vis[0] + vis[2]))] = True
        regions.append(region[geo.top_px_1x:])
    return regions


def web_text(gray: np.ndarray, web: np.ndarray) -> list[str] | None:
    """Tesseract tokens inside the bounding box of the web views on screen, or None when none is or Tesseract
    takes over OCR_TIMEOUT_S."""
    ys, xs = np.nonzero(web)
    if len(ys) == 0 or np.ptp(ys) < 7 or np.ptp(xs) < 7:
        return None
    crop = gray[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    crop = cv2.resize(crop, None, fx=OCR_PX_PER_PT, fy=OCR_PX_PER_PT, interpolation=cv2.INTER_CUBIC)
    try:
        data = pytesseract.image_to_data(crop, config=OCR_CONFIG, output_type=pytesseract.Output.DICT, timeout=OCR_TIMEOUT_S)
    except RuntimeError:
        return None
    words = [t for t, c in zip(data["text"], data["conf"]) if t.strip() and float(c) >= OCR_MIN_CONFIDENCE]
    return fx.tokens(" ".join(words))


def web_text_scores(video: np.ndarray, replay: np.ndarray, web: np.ndarray, sampled: bool) -> dict[str, float | None]:
    """Recall and precision of the replay's web view words against the recording's, on sampled still frames."""
    video_words = web_text(video, web) if sampled else None
    if not video_words:
        return {"text_recall_web": None, "text_precision_web": None}
    replay_words = web_text(replay, web)
    if replay_words is None and web.any():
        return {"text_recall_web": None, "text_precision_web": None}
    recall, precision = fx.text_recall_precision(video_words, replay_words or [])
    return {"text_recall_web": recall, "text_precision_web": precision}


def p50(values: list[float]) -> float | None:
    clean = [v for v in values if v is not None and not np.isnan(v)]
    return round(fx.quantile(clean, 0.5), 4) if clean else None


def replay_frames(run_dir: Path, viewer: str, times: list[float], session_id: str, fps: float,
                  frames_dir: Path | None, v1_bin: Path | None) -> list[str | None]:
    """The rendered replay frame for each time: rendered here for step, compose and v1, or listed in frames_dir."""
    if viewer == "v1":
        if v1_bin is None:
            raise SystemExit("--viewer v1 needs --v1-bin")
        frames_dir = run_dir / "eval" / "cache" / f"motion-replay-v1-{fps:g}"
        frames_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run(["node", str(v1_bin), "render", str(run_dir / "logs.jsonl"), "--output", str(frames_dir),
                        "--at", ",".join(str(round(t)) for t in times), "--session", session_id, "--no-touches"],
                       check=True, stdout=subprocess.DEVNULL)
    if viewer in ("frames", "v1"):
        if frames_dir is None:
            raise SystemExit("--viewer frames needs --frames-dir")
        index = json.loads((frames_dir / "frames.json").read_text())["frames"]
        index = sorted((f for f in index if f.get("file")), key=lambda f: f["timeMs"])
        frame_times = [f["timeMs"] for f in index]
        return [str(frames_dir / index[max(0, bisect.bisect_right(frame_times, t) - 1)]["file"]) for t in times]
    renders = run_dir / "eval" / "cache" / f"motion-replay-{viewer}-{fps:g}"
    renders.mkdir(parents=True, exist_ok=True)
    times_path = renders / "times.json"
    times_path.write_text(json.dumps(times))
    args = [str(PLAYER_DIR / "render.js"), str(run_dir / "logs.jsonl"), str(renders), "--at-file", str(times_path),
            "--no-touches", "--session", session_id]
    run_node(args + (["--step"] if viewer == "step" else []))
    rendered = json.loads((renders / "frames.json").read_text())["frames"]
    return [str(renders / f["file"]) if f["file"] else None for f in rendered]


def score(run_dir: Path, viewers: list[str], fps: float, frames_dir: Path | None, screens_path: Path,
          v1_bin: Path | None = None) -> list[dict[str, Any]]:
    """Scores each viewer against the recording, reading and preparing each recording frame once."""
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
    paths = {v: replay_frames(run_dir, v, times, summary["session_id"], fps, frames_dir, v1_bin) for v in viewers}

    top = geo.top_px_1x
    regions = box_regions(run_dir, summary["session_id"], times, geo, run_dir / "eval" / "cache")
    webs = web_regions(run_dir / "eval" / "cache", geo)
    rows: dict[str, list[dict[str, Any]]] = {v: [] for v in viewers}
    last_change_ms = {v: -1e18 for v in viewers}
    previous_video: dict[str, np.ndarray | None] = {v: None for v in viewers}
    previous_replay_hash: dict[str, str | None] = {v: None for v in viewers}
    for i, (sample, t, region, web) in enumerate(zip(samples, times, regions, webs)):
        if all(paths[v][i] is None for v in viewers):
            continue
        video_bgr = cv2.imread(sample.path)
        video = to_points_gray(video_bgr, geo)
        video_rgb = to_points_rgb(video_bgr, geo)[top:]
        video_edges = edge_map(video[top:], 1.5)
        sample_text = i % TEXT_EVERY_SAMPLES == 0 and sample.pts_ms - min(last_change_ms.values()) > TEXT_STILL_MS
        for v in viewers:
            replay_path = paths[v][i]
            if replay_path is None:
                continue
            replay_bgr = cv2.imread(replay_path)
            replay = to_points_gray(replay_bgr, geo)
            pixels = pixel_diff.scores(video_rgb, to_points_rgb(replay_bgr, geo)[top:], region, web=web)
            before = previous_video[v]
            video_changed = before is not None and changed(video[top:], before[top:])
            if video_changed:
                last_change_ms[v] = sample.pts_ms
            replay_hash = hashlib.sha1(replay[top:].tobytes()).hexdigest()
            replay_edges = edge_map(replay[top:], 1.5)
            in_motion = sample.pts_ms - last_change_ms[v] <= MOTION_WINDOW_MS
            rows[v].append({
                "pts_ms": round(sample.pts_ms, 1), "app_ms": round(t), "motion": int(in_motion),
                "video_changed": int(video_changed),
                "replay_changed": int(previous_replay_hash[v] is not None and replay_hash != previous_replay_hash[v]),
                "ssim_edges": round(float(structural_similarity(video_edges, replay_edges, data_range=1.0)), 4),
                **web_text_scores(video[top:], replay[top:], web, sample_text),
                "shift_pt": None if not in_motion else shift_error_pt(video_edges, replay_edges),
                **{k: None if value is None else round(value, 4) for k, value in pixels.items()},
            })
            previous_video[v], previous_replay_hash[v] = video, replay_hash
    return [write_result(run_dir, summary, v, fps, rows[v]) for v in viewers]


def write_result(run_dir: Path, summary: dict[str, Any], viewer: str, fps: float, rows: list[dict[str, Any]]) -> dict[str, Any]:
    motion = [r for r in rows if r["motion"]]
    still = [r for r in rows if not r["motion"]]
    motion_seconds = len(motion) / fps
    result = {
        "run_id": summary.get("run_id"), "arm": summary.get("arm"), "viewer": viewer, "fps": fps,
        "samples": len(rows), "motion_samples": len(motion),
        "ssim_edges_motion": p50([r["ssim_edges"] for r in motion]),
        "ssim_edges_still": p50([r["ssim_edges"] for r in still]),
        "ssim_edges_all": p50([r["ssim_edges"] for r in rows]),
        "text_recall_web_still": p50([r["text_recall_web"] for r in still]),
        "text_precision_web_still": p50([r["text_precision_web"] for r in still]),
        "text_samples_web": sum(1 for r in still if r["text_recall_web"] is not None),
        "shift_pt_motion": p50([r["shift_pt"] for r in motion]),
        **{f"{m}_{window}": p50([r[m] for r in group]) for m in PIXEL_METRICS
           for window, group in (("motion", motion), ("still", still))},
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
    parser.add_argument("--viewer", choices=["step", "compose", "v1", "frames"], action="append",
                        help="repeat to score several viewers in one pass over the recording (default compose)")
    parser.add_argument("--v1-bin", type=Path)
    parser.add_argument("--frames-dir", type=Path)
    parser.add_argument("--fps", type=float, default=30.0)
    parser.add_argument("--screens", type=Path, default=Path(__file__).resolve().parent / "screens.json")
    args = parser.parse_args()
    for result in score(args.run_dir, args.viewer or ["compose"], args.fps, args.frames_dir, args.screens, args.v1_bin):
        print(json.dumps(result))


if __name__ == "__main__":
    main()
