#!/usr/bin/env python3
"""Score one run's session replay against its Revyl screen recording.

    python eval/score_run.py <run_dir> [--screens eval/screens.json]

Reads <run_dir>/{logs.jsonl,recording.mp4,run.json}; writes <run_dir>/eval/frames.csv,
<run_dir>/eval/summary.json and side-by-side PNGs under <run_dir>/eval/side_by_side/.
See eval/README.md for each metric.
"""

from __future__ import annotations

import argparse
import bisect
import csv
import gzip
import hashlib
import json
import math
import multiprocessing
import os
import shutil
import subprocess
import sys
from concurrent.futures import ProcessPoolExecutor
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any

import cv2
import numpy as np
import pytesseract
from skimage.metrics import structural_similarity

import fidelity as fx

EVAL_DIR: Path = Path(__file__).resolve().parent
PLAYER_DIR: Path = EVAL_DIR.parent
ALIGN_DOWNSCALE: int = 4
OCR_PX_PER_PT: float = 3.0
OCR_MIN_CONFIDENCE: float = 50.0
OCR_CONFIG: str = "--psm 11"
CHANGE_PIXEL_DELTA: int = 24
REGION_EDGE_DELTA: int = 6
OCR_GEOMETRY_MIN_CONFIDENCE: float = 20.0
CHANGE_PIXEL_SHARE: float = 0.002
CHANGE_WIDTH_PX: int = 96
BLUE: tuple[int, int, int] = (0xB2, 0x72, 0x00)
ORANGE: tuple[int, int, int] = (0x00, 0x9F, 0xE6)

FRAME_COLUMNS: list[str] = [
    "sample", "video_pts_ms", "video_epoch_ms", "replay_time_ms", "replay_index", "replay_sequence",
    "replay_frame_time_ms", "replay_scr", "video_label", "replay_label", "label_agree", "both_unknown",
    "n_replay_boxes", "n_detected_boxes", "mean_best_iou", "recall_iou50", "precision_iou50",
    "text_label_frame_iou", "n_ocr_tokens", "n_replay_tokens", "text_recall", "text_precision",
    "ssim_gray", "ssim_edges", "align_ncc", "video_changing", "scroll_pt", "state", "text_recall_native",
    "n_web_tokens",
]
METRICS: list[str] = ["mean_best_iou", "recall_iou50", "precision_iou50", "text_label_frame_iou",
                      "text_recall", "text_precision", "ssim_gray", "ssim_edges", "text_recall_native"]


@dataclass
class Geometry:
    """Maps video pixels to viewport points; scale_x and scale_y are video pixels per point."""

    vp_w: float
    vp_h: float
    vp_scale: float
    video_w: int
    video_h: int
    ignore_top_pt: float

    @property
    def scale_x(self) -> float:
        return self.video_w / self.vp_w

    @property
    def scale_y(self) -> float:
        return self.video_h / self.vp_h

    @property
    def points_size(self) -> tuple[int, int]:
        return int(round(self.vp_w)), int(round(self.vp_h))

    @property
    def top_px_1x(self) -> int:
        return int(round(self.ignore_top_pt))


@dataclass
class Sample:
    index: int
    pts_ms: float
    path: str
    changing: bool = False
    words: list[tuple[str, float, list[float]]] = field(default_factory=list)


def run_node(args: list[str]) -> None:
    subprocess.run(["node", *args], check=True, cwd=PLAYER_DIR, stdout=subprocess.DEVNULL)


def to_points_gray(image_bgr: np.ndarray, geo: Geometry) -> np.ndarray:
    gray = cv2.cvtColor(image_bgr, cv2.COLOR_BGR2GRAY) if image_bgr.ndim == 3 else image_bgr
    if gray.shape[1] == geo.points_size[0] and gray.shape[0] == geo.points_size[1]:
        return gray
    return cv2.resize(gray, geo.points_size, interpolation=cv2.INTER_AREA)


def edge_map(gray_points: np.ndarray, sigma: float) -> np.ndarray:
    """Normalized wireframe form: Canny edges, dilated, then blurred, as float in [0, 1]."""
    edges = cv2.Canny(cv2.GaussianBlur(gray_points, (3, 3), 0), 40, 120)
    edges = cv2.dilate(edges, np.ones((3, 3), np.uint8))
    return cv2.GaussianBlur(edges.astype(np.float32) / 255.0, (0, 0), sigma)


def alignment_vector(gray_points: np.ndarray, geo: Geometry) -> np.ndarray:
    cropped = gray_points[geo.top_px_1x:]
    edges = edge_map(cropped, 2.0)
    small = cv2.resize(edges, (max(1, edges.shape[1] // ALIGN_DOWNSCALE), max(1, edges.shape[0] // ALIGN_DOWNSCALE)),
                       interpolation=cv2.INTER_AREA)
    return small.ravel()


def ocr_words(job: tuple[str, float, float, int]) -> list[tuple[str, float, list[float]]]:
    """Tesseract words in the sample below the ignored top band, as (text, confidence, box in points)."""
    path, scale_x, scale_y, top_pt = job
    image = cv2.imread(path, cv2.IMREAD_GRAYSCALE)
    top_px = int(round(top_pt * scale_y))
    cropped = image[top_px:]
    up = max(1.0, OCR_PX_PER_PT / min(scale_x, scale_y))
    if up > 1.0:
        cropped = cv2.resize(cropped, None, fx=up, fy=up, interpolation=cv2.INTER_CUBIC)
    data = pytesseract.image_to_data(cropped, config=OCR_CONFIG, output_type=pytesseract.Output.DICT)
    words = []
    for text, conf, x, y, w, h in zip(data["text"], data["conf"], data["left"], data["top"], data["width"], data["height"]):
        text = text.strip()
        if not text or float(conf) < 0:
            continue
        box = [x / up / scale_x, (y / up + top_px) / scale_y, w / up / scale_x, h / up / scale_y]
        words.append((text, float(conf), [round(v, 2) for v in box]))
    return words


def visible_in_render(box: fx.ReplayBox, gradient: np.ndarray, min_share: float = 0.3) -> bool:
    """Whether a shape's outline shows in the replay's own render: at least min_share of its
    perimeter crosses an intensity edge. Same-colour containers fail, and no image detector could
    find them, so they are left out of layout scoring. Text, images and placeholders always pass."""
    if box.kind != "s":
        return True
    h, w = gradient.shape
    x0, y0 = int(round(box.visible[0])), int(round(box.visible[1]))
    x1, y1 = int(round(box.visible[0] + box.visible[2])) - 1, int(round(box.visible[1] + box.visible[3])) - 1
    x0, y0, x1, y1 = max(0, x0), max(0, y0), min(w - 1, x1), min(h - 1, y1)
    if x1 <= x0 or y1 <= y0:
        return False
    perimeter = np.concatenate([gradient[y0, x0:x1 + 1], gradient[y1, x0:x1 + 1], gradient[y0:y1 + 1, x0], gradient[y0:y1 + 1, x1]])
    return float((perimeter > REGION_EDGE_DELTA).mean()) >= min_share


def contour_boxes(gray_points: np.ndarray, geo: Geometry) -> list[fx.Box]:
    """Element boxes in points from two detectors at 2 pixels per point, below the ignored band:
    blobs of Canny edges dilated to join glyphs into words (boxes shrunk back by the dilation), and
    flat regions enclosed by low-contrast edges at 1x (grown back by the gradient's reach), which
    find panels, cells and bars that Canny's thresholds miss."""
    big = cv2.resize(gray_points, None, fx=2, fy=2, interpolation=cv2.INTER_CUBIC)
    top = geo.top_px_1x * 2
    band = big[top:]
    boxes: list[fx.Box] = []
    edges = cv2.Canny(cv2.GaussianBlur(band, (5, 5), 0), 20, 50)
    blobs = cv2.dilate(edges, np.ones((3, 7), np.uint8), iterations=2)
    contours, _ = cv2.findContours(blobs, cv2.RETR_LIST, cv2.CHAIN_APPROX_SIMPLE)
    for contour in contours:
        x, y, w, h = cv2.boundingRect(contour)
        boxes.append(((x + 6) / 2, (y + 2 + top) / 2, (w - 12) / 2, (h - 4) / 2))
    smooth = cv2.GaussianBlur(gray_points[geo.top_px_1x:], (0, 0), 1.0)
    gradient = cv2.morphologyEx(smooth, cv2.MORPH_GRADIENT, np.ones((5, 5), np.uint8))
    count, _, stats, _ = cv2.connectedComponentsWithStats((gradient <= REGION_EDGE_DELTA).astype(np.uint8), connectivity=4)
    for x, y, w, h, area in stats[1:]:
        if area >= 16:
            boxes.append((x - 2.0, y - 2.0 + geo.top_px_1x, w + 4.0, h + 4.0))
    return boxes


def read_video_samples(video: Path, cache: Path, fps: float, geo_ignore_top_pt: float,
                       vp: tuple[float, float]) -> tuple[list[Sample], list[float], list[bool], dict[str, Any]]:
    """Streams the video once: saves one JPEG per 1/fps seconds (the frame on screen at that pts)
    and flags every decoded frame whose pixels changed from the previous one."""
    capture = cv2.VideoCapture(str(video))
    if not capture.isOpened():
        raise SystemExit(f"cannot open {video}")
    width, height = int(capture.get(cv2.CAP_PROP_FRAME_WIDTH)), int(capture.get(cv2.CAP_PROP_FRAME_HEIGHT))
    top_px = int(round(geo_ignore_top_pt * height / vp[1]))
    step = 1000.0 / fps
    samples: list[Sample] = []
    times: list[float] = []
    changed: list[bool] = []
    previous_small: np.ndarray | None = None
    previous_frame: np.ndarray | None = None
    target = 0.0
    frame_count = 0
    last_pts = 0.0

    def emit(frame: np.ndarray, at: float) -> None:
        path = cache / f"{len(samples):05d}.jpg"
        cv2.imwrite(str(path), frame, [cv2.IMWRITE_JPEG_QUALITY, 92])
        samples.append(Sample(len(samples), at, str(path)))

    while True:
        ok, frame = capture.read()
        if not ok:
            break
        pts = float(capture.get(cv2.CAP_PROP_POS_MSEC))
        frame_count += 1
        while previous_frame is not None and target < pts - 0.5:
            emit(previous_frame, target)
            target += step
        small = cv2.cvtColor(frame[top_px:], cv2.COLOR_BGR2GRAY)
        small = cv2.resize(small, (CHANGE_WIDTH_PX, max(1, CHANGE_WIDTH_PX * small.shape[0] // small.shape[1])),
                           interpolation=cv2.INTER_AREA)
        if previous_small is None:
            changed.append(False)
        else:
            share = float((cv2.absdiff(small, previous_small) > CHANGE_PIXEL_DELTA).mean())
            changed.append(share > CHANGE_PIXEL_SHARE)
        times.append(pts)
        previous_small, previous_frame, last_pts = small, frame, pts
    capture.release()
    if previous_frame is not None:
        frame_ms = (last_pts / max(1, frame_count - 1)) if frame_count > 1 else step
        while target <= last_pts + frame_ms - 0.5:
            emit(previous_frame, target)
            target += step
    info = {"width": width, "height": height, "decoded_frames": frame_count,
            "duration_ms": round(last_pts + (last_pts / max(1, frame_count - 1) if frame_count > 1 else 0), 1)}
    return samples, times, changed, info


def cached_ocr(samples: list[Sample], geo: Geometry, cache: Path, workers: int, video: Path) -> None:
    key = hashlib.sha1(json.dumps([video.stat().st_size, video.stat().st_mtime_ns, len(samples), geo.ignore_top_pt,
                                   OCR_PX_PER_PT, OCR_CONFIG]).encode()).hexdigest()[:12]
    path = cache / f"ocr-{key}.json"
    if path.exists():
        for sample, words in zip(samples, json.loads(path.read_text())):
            sample.words = [tuple(w) for w in words]  # type: ignore[misc]
        return
    jobs = [(s.path, geo.scale_x, geo.scale_y, geo.ignore_top_pt) for s in samples]
    os.environ.setdefault("OMP_THREAD_LIMIT", "1")
    with ProcessPoolExecutor(max_workers=workers, mp_context=multiprocessing.get_context("spawn")) as pool:
        results = list(pool.map(ocr_words, jobs, chunksize=4))
    for sample, words in zip(samples, results):
        sample.words = words
    path.write_text(json.dumps(results))


def replay_text_tokens(frame: dict[str, Any], ignore_top_pt: float) -> list[str]:
    out: list[str] = []
    for wf in frame["wireframes"]:
        for line in wf.get("lines", []):
            box = line["b"]
            if line["vf"] >= 0.5 and box[1] + box[3] / 2 >= ignore_top_pt:
                out += fx.tokens(line["s"])
    return out


def web_view_text(run_dir: Path, session_id: str, viewport: tuple[float, float], times_ms: list[int],
                  cache: Path) -> dict[int, list[list[Any]]]:
    """Words the viewer's web view pages show at each time, from web_text.mjs, keyed by epoch ms."""
    if not times_ms:
        return {}
    embed = os.environ.get("WEB_EMBED")
    if not embed:
        raise SystemExit("the run recorded web view pages: set WEB_EMBED to the viewer's embed directory (eval/ci/setup.sh)")
    times_path, out_path = cache / "web-times.json", cache / "web-text.json"
    times_path.write_text(json.dumps(times_ms))
    run_node([str(EVAL_DIR / "web_text.mjs"), str(run_dir / "logs.jsonl"), "--embed", embed, "--session", session_id,
              "--viewport", f"{viewport[0]},{viewport[1]}", "--times", str(times_path), "--out", str(out_path)])
    result = json.loads(out_path.read_text())
    return dict(zip(result["times"], result["words"]))


def video_tokens(words: list[tuple[str, float, list[float]]]) -> list[str]:
    return [t for text, conf, _ in words if conf >= OCR_MIN_CONFIDENCE for t in fx.tokens(text)]


def draw_boxes(image: np.ndarray, boxes: list[fx.Box], color: tuple[int, int, int], scale: float) -> None:
    for x, y, w, h in boxes:
        cv2.rectangle(image, (int(x * scale), int(y * scale)), (int((x + w) * scale), int((y + h) * scale)), color, 1)


def side_by_side(path: Path, video_bgr: np.ndarray, replay_bgr: np.ndarray, geo: Geometry, detected: list[fx.Box],
                 scored: list[fx.Box], header: list[str]) -> None:
    size = (geo.points_size[0] * 2, geo.points_size[1] * 2)
    left = cv2.resize(video_bgr, size, interpolation=cv2.INTER_AREA)
    right = cv2.resize(replay_bgr, size, interpolation=cv2.INTER_CUBIC)
    draw_boxes(left, detected, ORANGE, 2)
    draw_boxes(right, scored, BLUE, 2)
    gap = np.full((size[1], 8, 3), 255, np.uint8)
    body = np.hstack([left, gap, right])
    head = np.full((22 * len(header) + 10, body.shape[1], 3), 255, np.uint8)
    for i, line in enumerate(header):
        cv2.putText(head, line, (8, 22 * (i + 1)), cv2.FONT_HERSHEY_SIMPLEX, 0.55, (0, 0, 0), 1, cv2.LINE_AA)
    cv2.imwrite(str(path), np.vstack([head, body]))


def none_if_nan(value: float | None) -> float | None:
    return None if value is None or (isinstance(value, float) and np.isnan(value)) else value


def fmt(value: Any) -> Any:
    if value is None:
        return ""
    if isinstance(value, float):
        return f"{value:.4f}"
    return value


def cost_metrics(run_dir: Path, run: dict[str, Any], session_id: str | None, frames: list[dict[str, Any]],
                 video_info: dict[str, Any]) -> dict[str, Any]:
    """Bytes, main-thread time and CPU per minute of the run window: first step to run.json's
    end_epoch_ms, else the replay session's first to last record."""
    steps = run.get("steps") or []
    start = float(steps[0]["t_epoch_ms"]) if steps else float(frames[0]["timeMs"]) if frames else 0.0
    end = float(run.get("end_epoch_ms") or (frames[-1]["timeMs"] if frames else start))
    if end <= start and video_info.get("duration_ms"):
        end = start + float(video_info["duration_ms"])
    minutes = max(1e-9, (end - start) / 60000)
    bodies: dict[str, list[str]] = {}
    for line in (run_dir / "logs.jsonl").read_text().splitlines():
        if not line.strip():
            continue
        for resource in json.loads(line).get("resourceLogs", []):
            for scope in resource.get("scopeLogs", []):
                for record in scope.get("logRecords", []):
                    name = record.get("eventName") or ""
                    attributes = {kv["key"]: kv["value"] for kv in record.get("attributes", [])}
                    sid = attributes.get("session.id", {}).get("stringValue")
                    body = (record.get("body") or {}).get("stringValue")
                    if name.startswith("session.replay.") and body and sid == session_id:
                        bodies.setdefault(name, []).append(body)
    all_bodies = [b for group in bodies.values() for b in group]
    out: dict[str, Any] = {"window_ms": [start, end], "window_minutes": round(minutes, 4)}
    if all_bodies:
        out.update({
            "replay_body_bytes_per_min": {k: round(sum(len(b.encode()) for b in v) / minutes) for k, v in sorted(bodies.items())},
            "replay_body_bytes_per_min_total": round(sum(len(b.encode()) for b in all_bodies) / minutes),
            "replay_body_gzip_bytes_per_min": round(len(gzip.compress("\n".join(all_bodies).encode(), 6)) / minutes),
            "replay_records": {k: len(v) for k, v in sorted(bodies.items())},
        })
    requests = run_dir / "requests.jsonl"
    if requests.exists():
        rows = [json.loads(l) for l in requests.read_text().splitlines() if l.strip()]
        for path in sorted({r.get("path") for r in rows}):
            group = [r for r in rows if r.get("path") == path]
            key = path.strip("/").replace("/", "_")
            out[f"{key}_wire_bytes_per_min"] = round(sum(r.get("wire_bytes", 0) for r in group) / minutes)
            out[f"{key}_raw_bytes_per_min"] = round(sum(r.get("raw_bytes", 0) for r in group) / minutes)
    walks = [(f["timeMs"], f["stats"]) for f in frames if f.get("stats")]
    if len(walks) >= 2:
        (t0, (w0, us0, *_)), (t1, (w1, us1, *_)) = walks[0], walks[-1]
        out["walks"] = w1 - w0
        out["main_thread_ms_per_min"] = round((us1 - us0) / 1000 / max(1e-9, (t1 - t0) / 60000), 2)
        out["main_thread_ms_per_walk"] = round((us1 - us0) / 1000 / (w1 - w0), 3) if w1 > w0 else None
        out["main_thread_share"] = round((us1 - us0) / 1000 / max(1e-9, t1 - t0), 5)
    perf = run_dir / "perf.jsonl"
    if perf.exists():
        samples: dict[float, float] = {}
        for line in perf.read_text().splitlines():
            if line.strip():
                for item in json.loads(line).get("items", []):
                    value = (item.get("cpu") or {}).get("app_percent")
                    if value is not None:
                        samples[item["timestamp"]] = float(value)
        if samples:
            values = list(samples.values())
            out["app_cpu_percent"] = {"n": len(values), "p50": fx.quantile(values, 0.5), "p90": fx.quantile(values, 0.9)}
    recording = run_dir / "recording.mp4"
    if recording.exists() and video_info.get("duration_ms"):
        out["recording_bytes_per_min"] = round(recording.stat().st_size / (video_info["duration_ms"] / 60000))
    return out


def score(run_dir: Path, screens_path: Path, fps: float, search_ms: int, step_ms: int, workers: int,
          keep_cache: bool, session: str | None, align: str) -> dict[str, Any]:
    run = json.loads((run_dir / "run.json").read_text())
    config = json.loads(screens_path.read_text())
    screens = config["screens"]
    out = run_dir / "eval"
    cache = out / "cache"
    (cache / "video").mkdir(parents=True, exist_ok=True)
    timeline_path = cache / "timeline.json"
    session_args = ["--session", session] if session else []
    run_node([str(EVAL_DIR / "wireframes.js"), str(run_dir / "logs.jsonl"), "--all", "--out", str(timeline_path), *session_args])
    timeline = json.loads(timeline_path.read_text())
    frames = timeline["frames"]
    base_summary = {"run_id": run.get("run_id"), "arm": run.get("arm"), "session_id": timeline["sessionId"]}
    if not frames:
        capture = cv2.VideoCapture(str(run_dir / "recording.mp4"))
        frame_rate = capture.get(cv2.CAP_PROP_FPS) or 0
        duration_ms = 1000 * capture.get(cv2.CAP_PROP_FRAME_COUNT) / frame_rate if frame_rate else 0
        capture.release()
        summary = {**base_summary, "status": "no_replay",
                   "cost": cost_metrics(run_dir, run, None, [], {"duration_ms": duration_ms})}
        (out / "summary.json").write_text(json.dumps(summary, indent=1) + "\n")
        (out / "frames.csv").write_text(",".join(FRAME_COLUMNS) + "\n")
        return summary

    renders = cache / "replay"
    if renders.exists():
        shutil.rmtree(renders)
    session_id = timeline["sessionId"]
    v1_bin = os.environ.get("V1_BIN")
    if not v1_bin:
        raise SystemExit("set V1_BIN to the viewer's bin/otel-session-replay.mjs (eval/ci/setup.sh): replay frames are drawn by the viewer")
    run_node([v1_bin, "render", str(run_dir / "logs.jsonl"), "--output", str(renders), "--session", session_id, "--no-touches",
              "--at", ",".join(str(f["timeMs"]) for f in frames)])
    render_index = json.loads((renders / "frames.json").read_text())["frames"]
    replay_png = [str(renders / entry["file"]) for entry in render_index]

    vp_w, vp_h, vp_scale = frames[0]["viewport"]
    ignore_top = float(config.get("ignore_top_pt", 0))
    samples, decoded_times, decoded_changed, video_info = read_video_samples(
        run_dir / "recording.mp4", cache / "video", fps, ignore_top, (vp_w, vp_h))
    geo = Geometry(vp_w, vp_h, vp_scale, video_info["width"], video_info["height"], ignore_top)
    aspect_mismatch = abs(geo.scale_x / geo.scale_y - 1)
    cached_ocr(samples, geo, cache, workers, run_dir / "recording.mp4")

    replay_times = [f["timeMs"] for f in frames]
    replay_gray = [to_points_gray(cv2.imread(p), geo) for p in replay_png]
    replay_gradient = [cv2.morphologyEx(cv2.GaussianBlur(g, (0, 0), 1.0), cv2.MORPH_GRADIENT, np.ones((5, 5), np.uint8))
                       for g in replay_gray]
    replay_vectors = np.stack([alignment_vector(g, geo) for g in replay_gray])
    replay_tokens = [replay_text_tokens(f, ignore_top) for f in frames]

    video_color = [cv2.imread(s.path) for s in samples]
    video_gray = [to_points_gray(c, geo) for c in video_color]
    video_vectors = np.stack([alignment_vector(g, geo) for g in video_gray])
    sample_pts = [s.pts_ms for s in samples]

    declared_start = run.get("video_start_epoch_ms")
    steps = run.get("steps") or []
    touch_downs = sorted({t[0] for f in frames for t in f.get("touches", []) if t[1] == 0})
    actions_path = run_dir / "revyl" / "timeline.json"
    actions = json.loads(actions_path.read_text()).get("actions", []) if actions_path.exists() else []
    action_starts = [a["video_timestamp_start"] * 1000 for a in actions if a.get("video_timestamp_start") is not None]
    touch = fx.match_touch_offset(touch_downs, action_starts)
    frame_ms = float(np.median(np.diff(decoded_times))) if len(decoded_times) > 1 else 1000.0 / fps
    latency = None
    if touch is not None and align != "image":
        base, base_source = touch.video_start_epoch_ms, "touches"
        changed_ms = [t for t, c in zip(decoded_times, decoded_changed) if c]
        latency = fx.estimate_video_latency([d - base for d in touch_downs], changed_ms, frame_ms)
    elif declared_start is not None:
        base, base_source = float(declared_start), "video_start_epoch_ms"
    elif steps:
        base, base_source = float(steps[0]["t_epoch_ms"]), "first step"
    else:
        base, base_source = float(replay_times[0]), "first replay record"
    offsets = list(range(-search_ms, search_ms + 1, step_ms))
    curve = fx.similarity_curve(video_vectors, sample_pts, base, replay_times, replay_vectors, offsets)
    image_alignment = fx.choose_offset(offsets, curve)
    if latency is not None and align == "auto" and latency.latency_ms is not None:
        chosen, offset = "touches+latency", -int(round(latency.latency_ms))
    elif base_source == "touches":
        chosen, offset = "touches", 0
    else:
        chosen, offset = "image", image_alignment.offset_ms

    bursts_video = fx.change_bursts(decoded_times, decoded_changed)
    bursts = [(base + a + offset, base + b + offset) for a, b in bursts_video]
    video_span = (base + offset, base + offset + video_info["duration_ms"])

    sample_replay_times = [base + s.pts_ms + offset for s in samples]
    has_web = lambda i: i is not None and any(wf["k"] == "p" and wf.get("lb") == fx.WEB_LABEL for wf in frames[i]["wireframes"])
    web_times: set[int] = set()
    if b"session.replay.web" in (run_dir / "logs.jsonl").read_bytes():
        web_times = {round(f["timeMs"]) for i, f in enumerate(frames) if has_web(i)}
        web_times |= {round(t) for t in sample_replay_times if has_web(fx.frame_index_at(replay_times, t))}
    web_words = web_view_text(run_dir, session_id, (vp_w, vp_h), sorted(web_times), cache)

    def web_tokens(frame: dict[str, Any], time_ms: float) -> list[str]:
        words = web_words.get(round(time_ms))
        if not words:
            return []
        return replay_text_tokens({"wireframes": [{"lines": fx.web_view_words(words, frame["wireframes"])}]}, ignore_top)

    replay_labels = [fx.classify_screen(t + web_tokens(f, f["timeMs"]), screens)[0] for t, f in zip(replay_tokens, frames)]

    rows: list[dict[str, Any]] = []
    sample_details: list[dict[str, Any]] = []
    norm_video = fx.normalize_vectors(video_vectors)
    norm_replay = fx.normalize_vectors(replay_vectors)
    for sample, color, gray, replay_time in zip(samples, video_color, video_gray, sample_replay_times):
        index = fx.frame_index_at(replay_times, replay_time)
        o_tokens = video_tokens(sample.words)
        video_label = fx.classify_screen(o_tokens, screens)[0]
        changing = any(a <= sample.pts_ms <= b for a, b in bursts_video)
        row: dict[str, Any] = {"sample": sample.index, "video_pts_ms": round(sample.pts_ms, 1),
                               "video_epoch_ms": round(base + sample.pts_ms), "replay_time_ms": round(replay_time),
                               "video_label": video_label, "n_ocr_tokens": len(set(o_tokens)),
                               "video_changing": int(changing)}
        if index is None:
            rows.append(row)
            continue
        frame = frames[index]
        words: list[fx.Box] = [tuple(w[2]) for w in sample.words if w[1] >= OCR_GEOMETRY_MIN_CONFIDENCE]  # type: ignore[misc]
        lines = fx.group_words_into_lines(words)
        viewport = (vp_w, vp_h)
        blobs = fx.drop_boxes_inside(contour_boxes(gray, geo), lines)
        detected = fx.dedupe_boxes(fx.filter_detected_boxes(lines + blobs, viewport))
        boxes = [b for b in fx.replay_boxes(frame["wireframes"], viewport, ignore_top)
                 if visible_in_render(b, replay_gradient[index])]
        layout = fx.layout_score(boxes, detected, words)
        r_web = web_tokens(frame, replay_time)
        r_tokens = replay_tokens[index] + r_web
        recall, precision = fx.text_recall_precision(o_tokens, r_tokens)
        recall_native = fx.text_recall_precision(o_tokens, replay_tokens[index])[0]
        replay_label = fx.classify_screen(r_tokens, screens)[0] if web_words else replay_labels[index]
        top = geo.top_px_1x
        replay_g = replay_gray[index]
        ssim_gray = structural_similarity(gray[top:], replay_g[top:], data_range=255)
        ssim_edges = structural_similarity(edge_map(gray[top:], 1.5), edge_map(replay_g[top:], 1.5), data_range=1.0)
        both_unknown = video_label == fx.UNKNOWN and replay_label == fx.UNKNOWN
        row.update({
            "replay_index": index, "replay_sequence": frame["sequence"], "replay_frame_time_ms": frame["timeMs"],
            "replay_scr": frame.get("screen") or "", "replay_label": replay_label,
            "label_agree": None if both_unknown else int(video_label == replay_label), "both_unknown": int(both_unknown),
            "n_replay_boxes": len(boxes), "n_detected_boxes": len(detected),
            "mean_best_iou": layout.mean_best_iou, "recall_iou50": layout.recall_at_50,
            "precision_iou50": layout.precision_at_50, "text_label_frame_iou": layout.text_label_frame_iou,
            "n_replay_tokens": len(set(r_tokens)), "text_recall": recall, "text_precision": precision,
            "text_recall_native": recall_native, "n_web_tokens": len(set(r_web)),
            "ssim_gray": float(ssim_gray), "ssim_edges": float(ssim_edges),
            "align_ncc": float(norm_video[sample.index] @ norm_replay[index]),
        })
        rows.append(row)
        sample_details.append({"row": row, "color": color, "index": index, "detected": detected,
                               "scored": [b.scored_box for b in boxes]})

    offsets = fx.scroll_offsets([r["video_label"] for r in rows], [s.words for s in samples], vp_h)
    for row, scroll in zip(rows, offsets):
        row["scroll_pt"] = None if scroll is None else round(scroll, 1)
        row["state"] = fx.scroll_state(row["video_label"], scroll, vp_h)
    recall_matched = fx.matched_recall([r["state"] for r in rows], [r.get("text_recall") for r in rows])

    with open(out / "frames.csv", "w", newline="") as fh:
        writer = csv.DictWriter(fh, FRAME_COLUMNS, lineterminator="\n")
        writer.writeheader()
        for row in rows:
            writer.writerow({k: fmt(row.get(k)) for k in FRAME_COLUMNS})

    scored_rows = [r for r in rows if r.get("replay_index") is not None]
    per_screen: dict[str, Any] = {}
    for label, group in [("all", scored_rows)] + sorted(fx.group_by(scored_rows, lambda r: r["video_label"]).items()):
        stats = {m: fx.spread([r[m] for r in group if r.get(m) is not None]) for m in METRICS}
        agree = [r["label_agree"] for r in group if r["label_agree"] is not None]
        stats["screen_agreement"] = {"agree": sum(agree), "disagree": len(agree) - sum(agree),
                                     "both_unknown": sum(r["both_unknown"] for r in group),
                                     "rate": (sum(agree) / len(agree)) if agree else None}
        stats["n_frames"] = len(group)
        per_screen[label] = stats
    confusion: dict[str, dict[str, int]] = {}
    for r in scored_rows:
        confusion.setdefault(r["video_label"], {}).setdefault(r["replay_label"], 0)
        confusion[r["video_label"]][r["replay_label"]] += 1

    video_changes = fx.stable_label_changes([base + r["video_pts_ms"] + offset for r in rows], [r["video_label"] for r in rows])
    transitions = fx.label_transitions(replay_times, replay_labels)
    lags = fx.match_lags(video_changes, transitions)
    for lag in lags:
        lag["lag_declared_ms"] = None if lag["lag_ms"] is None else lag["lag_ms"] + offset
    lag_values = [l["lag_ms"] / 1000 for l in lags if l["lag_ms"] is not None]

    replay_changes = [f["timeMs"] for f in frames if f["changed"] and video_span[0] <= f["timeMs"] <= video_span[1]]
    missing_in_replay, missing_in_video = fx.missing_events(bursts, replay_changes)

    step_checks = []
    pixel_times = [base + r["video_pts_ms"] + offset for r in rows]
    step_ends = [float(s["t_epoch_ms"]) for s in steps[1:]] + [pixel_times[-1] if pixel_times else math.inf]
    for step, step_end in zip(steps, step_ends):
        t = float(step["t_epoch_ms"])
        label = step.get("screen_label")
        current_video = bisect.bisect_right(pixel_times, t) - 1
        if current_video >= 0 and rows[current_video]["video_label"] == label:
            on_video: float | None = t
        else:
            on_video = next((p for p, r in zip(pixel_times, rows) if p >= t and r["video_label"] == label), None)
        current_replay = fx.frame_index_at(replay_times, t)
        if current_replay is not None and replay_labels[current_replay] == label:
            on_replay: float | None = t
        else:
            on_replay = next((rt for rt, l in zip(replay_times, replay_labels) if rt >= t and l == label), None)
        reached = not step.get("unreached") and on_video is not None and on_video <= step_end
        step_checks.append({"t_epoch_ms": t, "action": step.get("action"), "name": step.get("name"), "screen_label": label,
                            "reached": reached,
                            "step_to_video_ms": None if on_video is None else round(on_video - t),
                            "step_to_replay_ms": None if on_replay is None else round(on_replay - t)})

    side_dir = out / "side_by_side"
    if side_dir.exists():
        shutil.rmtree(side_dir)
    side_dir.mkdir()
    rank_metric = "mean_best_iou" if any(d["row"]["mean_best_iou"] is not None for d in sample_details) else "ssim_gray"
    ranked = sorted((d for d in sample_details if d["row"][rank_metric] is not None),
                    key=lambda d: d["row"][rank_metric])
    picks: list[tuple[str, dict[str, Any]]] = [(f"worst-{i + 1}", d) for i, d in enumerate(ranked[:3])]
    if ranked:
        mid = len(ranked) // 2
        picks += [(f"median-{i + 1}", ranked[j]) for i, j in enumerate(sorted({mid, min(len(ranked) - 1, mid + 1)}))]
    side_files = []
    for name, d in picks:
        r = d["row"]
        replay_bgr = cv2.imread(replay_png[d["index"]])
        header = [f"sample {r['sample']}  video {r['video_pts_ms'] / 1000:.2f}s  replay seq {r['replay_sequence']}  "
                  f"offset {offset} ms",
                  f"video: {r['video_label']}  replay: {r['replay_label']}  (orange detected | blue replay)",
                  f"IoU {fmt(r['mean_best_iou'])}  R@.5 {fmt(r['recall_iou50'])}  "
                  f"P@.5 {fmt(r['precision_iou50'])}  text R {fmt(r['text_recall'])} P {fmt(r['text_precision'])}  "
                  f"SSIM {r['ssim_gray']:.2f}/{r['ssim_edges']:.2f}"]
        path = side_dir / f"{name}-s{r['sample']:05d}.png"
        side_by_side(path, d["color"], replay_bgr, geo, d["detected"], d["scored"], header)
        side_files.append(str(path.relative_to(out)))

    summary = {
        **base_summary, "status": "ok", "study": run.get("study"),
        "viewport": {"width": vp_w, "height": vp_h, "scale": vp_scale},
        "video": {**video_info, "px_per_pt_x": round(geo.scale_x, 4), "px_per_pt_y": round(geo.scale_y, 4),
                  "aspect_mismatch": round(aspect_mismatch, 4)},
        "replay": {"records": len(frames), "gaps": timeline.get("gaps", []), "span_ms": [replay_times[0], replay_times[-1]]},
        "alignment": {
            "chosen": chosen, "base_epoch_ms": base, "base_source": base_source, "offset_ms": offset,
            "aligned_video_start_epoch_ms": base + offset,
            "declared_video_start_epoch_ms": declared_start,
            "touches": None if touch is None else {
                **{k: v for k, v in asdict(touch).items() if k != "pairs"},
                "pairs_ms": [[round(t), round(a)] for t, a in touch.pairs]},
            "video_latency": None if latency is None else {
                "latency_ms": None if latency.latency_ms is None else round(latency.latency_ms, 1),
                "touches_used": latency.used, "frame_ms": round(latency.frame_ms, 2),
                "lag_ms_p10": round(fx.quantile(latency.lags_ms, 0.1), 1) if latency.lags_ms else None,
                "lag_ms_p50": round(fx.quantile(latency.lags_ms, 0.5), 1) if latency.lags_ms else None,
                "lags_ms": [round(v, 1) for v in latency.lags_ms],
                "stray_lags_ms": [round(v, 1) for v in latency.stray_lags_ms]},
            "image": {**asdict(image_alignment), "relative_to": base_source, "search_ms": search_ms,
                      "step_ms": step_ms, "sample_fps": fps,
                      "curve": [[o, None if np.isnan(c) else round(float(c), 5)] for o, c in zip(offsets, curve)]},
        },
        "cost": cost_metrics(run_dir, run, session_id, frames, video_info),
        "samples": {"total": len(rows), "scored": len(scored_rows), "no_replay": len(rows) - len(scored_rows)},
        "per_screen": per_screen,
        "text_recall_matched": recall_matched,
        "web_text": {"times": len(web_times), "samples_with_web_tokens": sum(1 for r in rows if r.get("n_web_tokens"))},
        "screen_confusion": confusion,
        "lag": {"events": lags, "stats_s": fx.spread(lag_values), "unmatched": sum(1 for l in lags if l["lag_ms"] is None),
                "note": "lag_ms is on the scoring clock (V0 and D, or the image offset). lag_declared_ms = lag_ms + offset_ms "
                        "is on the alignment base alone (touch anchor V0, or the declared start), so it includes D."},
        "missing": {"video_change_events": len(bursts), "replay_change_records": len(replay_changes),
                    "missing_in_replay": len(missing_in_replay), "missing_in_video": len(missing_in_video),
                    "window_ms": 500,
                    "missing_in_replay_events_ms": [[round(a - base - offset), round(b - base - offset)] for a, b in missing_in_replay],
                    "missing_in_video_records_ms": [round(t) for t in missing_in_video],
                    "note": "missing_in_replay_events_ms are video pts; missing_in_video_records_ms are replay epoch ms."},
        "steps": step_checks,
        "steps_not_reached": [c["name"] for c in step_checks if not c["reached"]],
        "side_by_side": side_files,
        "config": {"screens": str(screens_path), "ignore_top_pt": ignore_top, "ocr_px_per_pt": OCR_PX_PER_PT,
                   "ocr_min_confidence": OCR_MIN_CONFIDENCE, "ocr_config": OCR_CONFIG, "fuzzy_ratio": fx.FUZZY_RATIO},
    }
    (out / "summary.json").write_text(json.dumps(summary, indent=1) + "\n")
    if not keep_cache:
        shutil.rmtree(cache / "video", ignore_errors=True)
        shutil.rmtree(renders, ignore_errors=True)
    return summary


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--screens", type=Path, default=EVAL_DIR / "screens.json")
    parser.add_argument("--fps", type=float, default=4.0, help="video sampling rate for alignment and metrics")
    parser.add_argument("--search-ms", type=int, default=3000, help="alignment search half-width")
    parser.add_argument("--step-ms", type=int, default=50, help="alignment search step")
    parser.add_argument("--workers", type=int, default=4, help="OCR processes")
    parser.add_argument("--session", help="replay session id (default: the latest)")
    parser.add_argument("--align", choices=["auto", "touch", "image"], default="auto",
                        help="auto: touch anchor V0 plus the measured video latency D, else image similarity; "
                             "touch: V0 alone; image: image similarity alone")
    parser.add_argument("--keep-cache", action="store_true", help="keep sampled video frames and replay renders")
    args = parser.parse_args()
    summary = score(args.run_dir, args.screens, args.fps, args.search_ms, args.step_ms, args.workers,
                    args.keep_cache, args.session, args.align)
    if summary["status"] != "ok":
        print(f"{args.run_dir}: {summary['status']}")
        return
    a, everything = summary["alignment"], summary["per_screen"]["all"]
    p50 = lambda m, spec=".3f": "n/a" if everything[m].get("p50") is None else format(everything[m]["p50"], spec)
    im = a["image"]
    touch = a["touches"]
    touch_text = f"touches {touch['matched']}/{touch['actions']} matched, residual p50 {touch['residual_ms_p50']:.0f} ms; " if touch else "no touch match; "
    if a.get("video_latency"):
        touch_text += f"video latency D {a['video_latency']['latency_ms']} ms from {a['video_latency']['touches_used']} touches; "
    print(f"{args.run_dir}: aligned by {a['chosen']}, start {a['aligned_video_start_epoch_ms']:.0f}; {touch_text}"
          f"image offset {im['offset_ms']} ms vs {im['relative_to']} (plateau {im['plateau_ms']}, prominence {im['prominence']:.3f}, "
          f"half-width {im['half_width_ms']} ms); {summary['samples']['scored']} frames; p50 IoU {p50('mean_best_iou')}, "
          f"R@.5 {p50('recall_iou50')}, P@.5 {p50('precision_iou50', '')}, text R {p50('text_recall', '')} P {p50('text_precision', '')}, "
          f"SSIM {p50('ssim_gray')}/{p50('ssim_edges')}; screen agreement {everything['screen_agreement']['rate']}; "
          f"missing in replay {summary['missing']['missing_in_replay']}/{summary['missing']['video_change_events']}, "
          f"in video {summary['missing']['missing_in_video']}/{summary['missing']['replay_change_records']}")


if __name__ == "__main__":
    sys.path.insert(0, str(EVAL_DIR))
    main()
