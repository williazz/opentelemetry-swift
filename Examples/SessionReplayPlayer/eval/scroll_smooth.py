"""Scores how smoothly a replay scrolls against its recording.

    python eval/scroll_smooth.py <run_dir> --viewer step|compose|v1|frames [--v1-bin f] [--v1-arg=--flag ...]
        [--label name] [--frames-dir d]

Run score_run.py first: this reads its alignment from eval/summary.json. Scroll windows come from the
session's touch samples (tch): each drag whose finger travels at least MIN_DRAG_PT, mostly vertically,
from LEAD_MS before touch-down to TAIL_MS after lift-off or the next touch-down, whichever comes first.
Edge swipes (back gestures) and taps are left out.

Within each window every decoded recording frame is used, and the replay is rendered at the same app-clock
times. The vertical shift between consecutive frames is measured by phase correlation over the band between
BAND_TOP and BAND_BOTTOM of the viewport, giving a per-frame scroll velocity for the recording and for the
replay. Per run it reports, over all window frames both sides measure with confidence:

- velocity error: |replay velocity - recording velocity|, p50 and p95, in pt/s;
- jerk: RMS third difference of the cumulative scroll position, in pt/s^3, for both, and their ratio;
- held share: of frames where the recording moved at least MOVING_PT, the share where the replay
  moved less than HELD_PT (a held or dropped frame);
- position error: |replay position - recording position| along the window, p50 and p95, in pt.

Writes eval/scroll-<label>.json and eval/scroll-<label>.csv.
"""
from __future__ import annotations

import argparse
import csv
import json
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import cv2
import numpy as np

import fidelity as fx
from score_run import PLAYER_DIR, run_node

MIN_DRAG_PT: float = 80.0
MAX_SLOPE: float = 0.5
LEAD_MS: float = 100.0
TAIL_MS: float = 1500.0
BAND_TOP: float = 0.2
BAND_BOTTOM: float = 0.8
MOVING_PT: float = 1.0
HELD_PT: float = 0.25
MIN_RESPONSE: float = 0.05

TouchSample = tuple[float, int, float, float]


@dataclass
class Drag:
    down_ms: float
    up_ms: float
    dx_pt: float
    dy_pt: float


@dataclass
class Window:
    drag: Drag
    start_ms: float
    end_ms: float


def touch_samples(logs: Path) -> list[TouchSample]:
    """Every tch sample in the replay records, in time order."""
    samples: list[TouchSample] = []
    for line in logs.read_text().splitlines():
        if not line.strip():
            continue
        for resource in json.loads(line).get("resourceLogs", []):
            for scope in resource.get("scopeLogs", []):
                for record in scope.get("logRecords", []):
                    text = (record.get("body") or {}).get("stringValue") or ""
                    if '"tch"' not in text:
                        continue
                    try:
                        body = json.loads(text)
                    except json.JSONDecodeError:
                        continue
                    samples.extend((float(t), int(p), float(x), float(y)) for t, p, x, y in body.get("tch", []))
    return sorted(samples)


def drags(samples: list[TouchSample]) -> list[Drag]:
    out: list[Drag] = []
    down: TouchSample | None = None
    for sample in samples:
        if sample[1] == 0:
            down = sample
        elif sample[1] == 2 and down is not None:
            out.append(Drag(down[0], sample[0], sample[2] - down[2], sample[3] - down[3]))
            down = None
    return out


def scroll_windows(all_drags: list[Drag]) -> list[Window]:
    """Vertical drags long enough to scroll, each until the next touch-down or TAIL_MS after lift-off."""
    windows: list[Window] = []
    for i, drag in enumerate(all_drags):
        if abs(drag.dy_pt) < MIN_DRAG_PT or abs(drag.dx_pt) > MAX_SLOPE * abs(drag.dy_pt):
            continue
        next_down = all_drags[i + 1].down_ms if i + 1 < len(all_drags) else float("inf")
        windows.append(Window(drag, drag.down_ms - LEAD_MS, min(next_down, drag.up_ms + TAIL_MS)))
    return windows


def video_frames(video: Path, windows: list[Window], start_epoch_ms: float,
                 size: tuple[int, int]) -> list[list[tuple[float, np.ndarray]]]:
    """Each decoded recording frame inside a window, as (epoch ms, gray image at viewport points)."""
    capture = cv2.VideoCapture(str(video))
    if not capture.isOpened():
        raise SystemExit(f"cannot open {video}")
    out: list[list[tuple[float, np.ndarray]]] = [[] for _ in windows]
    last_end = max(w.end_ms for w in windows)
    while True:
        ok, frame = capture.read()
        if not ok:
            break
        epoch = start_epoch_ms + float(capture.get(cv2.CAP_PROP_POS_MSEC))
        if epoch > last_end:
            break
        for k, window in enumerate(windows):
            if window.start_ms <= epoch <= window.end_ms:
                out[k].append((epoch, cv2.resize(cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY), size, interpolation=cv2.INTER_AREA)))
    capture.release()
    return out


def replay_frames(run_dir: Path, viewer: str, label: str, times: list[float], session_id: str,
                  frames_dir: Path | None, v1_bin: Path | None, v1_args: list[str]) -> list[str | None]:
    """The replay frame rendered at each time: here for step, compose and v1, or listed in frames_dir."""
    rounded = [round(t) for t in times]
    if viewer == "v1":
        if v1_bin is None:
            raise SystemExit("--viewer v1 needs --v1-bin")
        frames_dir = run_dir / "eval" / "cache" / f"scroll-{label}"
        frames_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run(["node", str(v1_bin), "render", str(run_dir / "logs.jsonl"), "--output", str(frames_dir),
                        "--at", ",".join(map(str, rounded)), "--session", session_id, "--no-touches", *v1_args],
                       check=True, stdout=subprocess.DEVNULL)
    if viewer in ("v1", "frames"):
        if frames_dir is None:
            raise SystemExit("--viewer frames needs --frames-dir")
        index = json.loads((frames_dir / "frames.json").read_text())["frames"]
        by_time = {round(f["timeMs"]): f.get("file") for f in index}
        return [str(frames_dir / by_time[t]) if by_time.get(t) else None for t in rounded]
    renders = run_dir / "eval" / "cache" / f"scroll-{label}"
    renders.mkdir(parents=True, exist_ok=True)
    times_path = renders / "times.json"
    times_path.write_text(json.dumps(rounded))
    run_node([str(PLAYER_DIR / "render.js"), str(run_dir / "logs.jsonl"), str(renders), "--at-file", str(times_path),
              "--no-touches", "--session", session_id, *(["--step"] if viewer == "step" else [])])
    rendered = json.loads((renders / "frames.json").read_text())["frames"]
    return [str(renders / f["file"]) if f.get("file") else None for f in rendered]


def band(gray: np.ndarray) -> np.ndarray:
    h = gray.shape[0]
    return gray[int(h * BAND_TOP):int(h * BAND_BOTTOM)].astype(np.float32)


def shifts(images: list[np.ndarray]) -> tuple[np.ndarray, np.ndarray]:
    """Per-frame vertical content shift in points (positive when content moves up, as when scrolling down),
    with each phase-correlation peak response; an unchanged frame is a zero shift with full confidence."""
    bands = [band(i) for i in images]
    hann = cv2.createHanningWindow((bands[0].shape[1], bands[0].shape[0]), cv2.CV_32F)
    values, responses = [0.0], [1.0]
    for a, b in zip(bands, bands[1:]):
        if float(np.abs(a - b).max()) < 1.0:
            values.append(0.0)
            responses.append(1.0)
            continue
        (_, dy), response = cv2.phaseCorrelate(a, b, hann)
        values.append(-float(dy))
        responses.append(float(response))
    return np.array(values), np.array(responses)


def jerk_rms(position: np.ndarray, dt_s: float) -> float | None:
    if len(position) < 4:
        return None
    return float(np.sqrt(np.mean((np.diff(position, 3) / dt_s ** 3) ** 2)))


def score(run_dir: Path, viewer: str, label: str, frames_dir: Path | None, v1_bin: Path | None,
          v1_args: list[str]) -> dict[str, Any]:
    summary = json.loads((run_dir / "eval" / "summary.json").read_text())
    session_id = summary["session_id"]
    viewport = summary["viewport"]
    size = (int(round(viewport["width"])), int(round(viewport["height"])))
    windows = scroll_windows(drags(touch_samples(run_dir / "logs.jsonl")))
    result: dict[str, Any] = {"run_id": run_dir.name, "viewer": label, "alignment": summary["alignment"]["chosen"],
                              "windows": len(windows)}
    if not windows:
        return result
    recorded = video_frames(run_dir / "recording.mp4", windows, summary["alignment"]["aligned_video_start_epoch_ms"], size)
    files = replay_frames(run_dir, viewer, label, [t for frames in recorded for t, _ in frames], session_id,
                          frames_dir, v1_bin, v1_args)
    rows: list[dict[str, Any]] = []
    errors: list[float] = []
    position_errors: list[float] = []
    held, moving = 0, 0
    jerks_video: list[float] = []
    jerks_replay: list[float] = []
    cursor = 0
    for k, (window, frames) in enumerate(zip(windows, recorded)):
        paths = files[cursor:cursor + len(frames)]
        cursor += len(frames)
        if len(frames) < 4 or any(p is None for p in paths):
            continue
        replay = [cv2.resize(cv2.imread(p, cv2.IMREAD_GRAYSCALE), size, interpolation=cv2.INTER_AREA) for p in paths]
        epochs = np.array([t for t, _ in frames])
        dv, rv = shifts([g for _, g in frames])
        dr, rr = shifts(replay)
        dt = np.diff(epochs, prepend=epochs[0] - 1000 / 60) / 1000.0
        trusted = (rv >= MIN_RESPONSE) & (rr >= MIN_RESPONSE)
        pos_v, pos_r = np.cumsum(np.where(trusted, dv, 0)), np.cumsum(np.where(trusted, dr, 0))
        frame_dt = float(np.median(dt[1:]))
        jerks_video.append(jerk_rms(pos_v, frame_dt) or 0.0)
        jerks_replay.append(jerk_rms(pos_r, frame_dt) or 0.0)
        for i in range(1, len(frames)):
            rows.append({"window": k, "epoch_ms": round(epochs[i]), "t_ms": round(epochs[i] - window.drag.down_ms),
                         "video_shift_pt": round(dv[i], 3), "replay_shift_pt": round(dr[i], 3),
                         "video_response": round(rv[i], 3), "replay_response": round(rr[i], 3),
                         "video_pos_pt": round(pos_v[i], 2), "replay_pos_pt": round(pos_r[i], 2),
                         "trusted": bool(trusted[i])})
            if not trusted[i]:
                continue
            errors.append(abs(dr[i] - dv[i]) / dt[i])
            position_errors.append(abs(pos_r[i] - pos_v[i]))
            if abs(dv[i]) >= MOVING_PT:
                moving += 1
                held += abs(dr[i]) < HELD_PT
    quantile = lambda values, q: round(fx.quantile(values, q), 2) if values else None
    jerk_video = float(np.sqrt(np.mean(np.square(jerks_video)))) if jerks_video else None
    jerk_replay = float(np.sqrt(np.mean(np.square(jerks_replay)))) if jerks_replay else None
    result.update({
        "frames": len(rows),
        "trusted_frames": len(errors),
        "velocity_error_p50": quantile(errors, 0.5),
        "velocity_error_p95": quantile(errors, 0.95),
        "position_error_p50": quantile(position_errors, 0.5),
        "position_error_p95": quantile(position_errors, 0.95),
        "held_share": round(held / moving, 4) if moving else None,
        "moving_frames": moving,
        "jerk_rms_video": round(jerk_video, 1) if jerk_video is not None else None,
        "jerk_rms_replay": round(jerk_replay, 1) if jerk_replay is not None else None,
        "jerk_ratio": round(jerk_replay / jerk_video, 3) if jerk_video and jerk_replay is not None else None,
    })
    out = run_dir / "eval"
    (out / f"scroll-{label}.json").write_text(json.dumps(result, indent=1) + "\n")
    with (out / f"scroll-{label}.csv").open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]) if rows else ["window"])
        writer.writeheader()
        writer.writerows(rows)
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--viewer", choices=["step", "compose", "v1", "frames"], required=True)
    parser.add_argument("--label")
    parser.add_argument("--v1-bin", type=Path)
    parser.add_argument("--v1-arg", action="append", default=[])
    parser.add_argument("--frames-dir", type=Path)
    args = parser.parse_args()
    print(json.dumps(score(args.run_dir, args.viewer, args.label or args.viewer, args.frames_dir, args.v1_bin, args.v1_arg)))


if __name__ == "__main__":
    main()
