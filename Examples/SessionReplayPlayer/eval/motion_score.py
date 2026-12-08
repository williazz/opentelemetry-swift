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
which are backgrounds. Writes eval/motion-<viewer>.json and eval/motion-<viewer>.csv.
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
import pixel_diff
from score_run import (CHANGE_PIXEL_DELTA, CHANGE_PIXEL_SHARE, OCR_MIN_CONFIDENCE, PLAYER_DIR, Geometry, edge_map,
                       read_video_samples, run_node, to_points_gray)

MOTION_WINDOW_MS: float = 100.0
BACKGROUND_SHARE: float = 0.5
PIXEL_METRICS: tuple[str, ...] = ("pixel_diff", "mae_rgb", "pixel_diff_boxes", "mae_rgb_boxes", "pixel_diff_nontext", "text_share")
TEXT_PAD_PT: float = 3.0
TEXT_NEIGHBOURS: int = 1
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


class TextMasks:
    """The recording's text, from score_run.py's OCR of its own video samples, as a mask per motion sample.

    score_run.py reads words only at its sampling rate (4 fps), so each motion sample takes the words of the
    nearest OCR samples (TEXT_NEIGHBOURS on each side), each moved by the translation that maps that
    sample's frame onto this one, and padded by TEXT_PAD_PT. A scroll or push therefore carries its text
    with it; text that appears, fades or changes between OCR samples is covered only by the nearer sample.
    """

    def __init__(self, run_dir: Path, summary: dict[str, Any], samples: list[Any], geo: Geometry, top: int) -> None:
        cache = run_dir / "eval" / "cache"
        ocr = sorted(cache.glob("ocr-*.json"), key=lambda p: p.stat().st_mtime)
        if not ocr:
            raise SystemExit(f"{run_dir}: no score_run.py OCR cache in {cache}; rerun score_run.py")
        self.step_ms = 1000.0 / summary["alignment"]["image"]["sample_fps"]
        self.words = json.loads(ocr[-1].read_text())
        self.samples, self.pts = samples, [s.pts_ms for s in samples]
        self.geo, self.top = geo, top
        self.edges: dict[int, np.ndarray] = {}

    def _edges(self, k: int) -> np.ndarray:
        """Edges of this run's video sample nearest OCR sample k, which is at most half a motion frame off."""
        if k not in self.edges:
            at = k * self.step_ms
            i = min(max(0, bisect.bisect_left(self.pts, at) - 1), len(self.pts) - 1)
            j = min((i, min(i + 1, len(self.pts) - 1)), key=lambda n: abs(self.pts[n] - at))
            self.edges[k] = edge_map(to_points_gray(cv2.imread(self.samples[j].path), self.geo)[self.top:], 1.5)
        return self.edges[k]

    def mask(self, pts_ms: float, video_edges: np.ndarray) -> np.ndarray:
        h, w = video_edges.shape
        mask = np.zeros((h, w), dtype=bool)
        centre = int(round(pts_ms / self.step_ms))
        for k in range(centre - TEXT_NEIGHBOURS, centre + TEXT_NEIGHBOURS + 1):
            if not 0 <= k < len(self.words) or not self.words[k]:
                continue
            dx = dy = 0.0
            if k * self.step_ms != pts_ms:
                (dx, dy), response = cv2.phaseCorrelate(self._edges(k).astype(np.float64), video_edges.astype(np.float64))
                if response < 0.05:
                    dx = dy = 0.0
            for _, conf, (x, y, bw, bh) in self.words[k]:
                if conf < OCR_MIN_CONFIDENCE:
                    continue
                x0 = int(np.floor(x + dx - TEXT_PAD_PT))
                y0 = int(np.floor(y - self.top + dy - TEXT_PAD_PT))
                x1 = int(np.ceil(x + dx + bw + TEXT_PAD_PT))
                y1 = int(np.ceil(y - self.top + dy + bh + TEXT_PAD_PT))
                mask[max(0, y0):max(0, y1), max(0, x0):max(0, x1)] = True
        return mask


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
    text_masks = TextMasks(run_dir, summary, samples, geo, top)
    rows: dict[str, list[dict[str, Any]]] = {v: [] for v in viewers}
    last_change_ms = {v: -1e18 for v in viewers}
    previous_video: dict[str, np.ndarray | None] = {v: None for v in viewers}
    previous_replay_hash: dict[str, str | None] = {v: None for v in viewers}
    for i, (sample, t, region) in enumerate(zip(samples, times, regions)):
        if all(paths[v][i] is None for v in viewers):
            continue
        video_bgr = cv2.imread(sample.path)
        video = to_points_gray(video_bgr, geo)
        video_rgb = to_points_rgb(video_bgr, geo)[top:]
        video_edges = edge_map(video[top:], 1.5)
        text = text_masks.mask(sample.pts_ms, video_edges)
        for v in viewers:
            replay_path = paths[v][i]
            if replay_path is None:
                continue
            replay_bgr = cv2.imread(replay_path)
            replay = to_points_gray(replay_bgr, geo)
            pixels = pixel_diff.scores(video_rgb, to_points_rgb(replay_bgr, geo)[top:], region, text=text)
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
