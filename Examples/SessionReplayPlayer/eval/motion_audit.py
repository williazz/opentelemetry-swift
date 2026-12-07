"""Audits how smoothly a replay plays each class of motion against its recording.

    python eval/motion_audit.py <run_dir> --viewer step|compose|v1|frames [--label name] [--v1-bin f]
        [--v1-arg=--flag ...] [--frames-dir d] [--classes eval/apps/motion-classes.json] [--screens f]

Each scenario step is an event of the motion class eval/apps/motion-classes.json gives it. Its window runs
from LEAD_MS before the step's action shows in the recording (its revyl/timeline.json time plus the measured
video latency) to PRIMARY_MS after the action ends or the next action, whichever is first; a second class, when given, covers the rest of the time until
the next action. The launch step covers the time before the first action.

The recording is aligned to the app clock as score_run.py does (touch-downs against action times, minus the
measured video latency), so this needs no prior scoring. Every decoded recording frame in a window is kept at
a third of the viewport's points, below the status bar, and the replay is rendered at the same app-clock
times. Per frame and side it measures activity (the share of pixels that changed from the previous frame),
progress (how far the frame is from the window's first motion frame towards its last), and the vertical and
horizontal content shift by phase correlation. The recording side is cached in eval/audit-video.json, so
the recording can be deleted after the first viewer.

Per event it reports:

- held share: of frames where the recording moved, the share where the replay did not change at all;
- missing: the replay did not change in the window while the recording did;
- lag: when the replay reaches half its progress minus when the recording does, in ms;
- progress error: mean |replay - recording| progress from the recording's first to last moving frame,
  0 to 1 (0 is a replay that moves exactly as the recording does);
- progress velocity error: median |replay - recording| progress rate, in 1/s, and relative to the
  recording's median progress rate (1 is as far off as a frozen replay);
- shift velocity error: median |replay - recording| shift rate along the class's axis, in pt/s
  (scroll and programmatic-scroll vertical; paging, back-swipe and drawer horizontal).

Writes eval/audit-<label>.json, one row per event.
"""
from __future__ import annotations

import argparse
import json
import subprocess
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import cv2
import numpy as np

import fidelity as fx
from score_run import PLAYER_DIR, run_node
from scroll_smooth import drags, touch_samples

LEAD_MS: float = 100.0
PRIMARY_MS: float = 1200.0
MIN_SECONDARY_MS: float = 300.0
NEXT_GUARD_MS: float = 50.0
SHRINK: float = 3.0
PIXEL_DELTA: int = 8
MOVING_SHARE: float = 0.002
STILL_SHARE: float = 1e-4
MIN_RESPONSE: float = 0.05
AXIS: dict[str, int] = {"scroll": 0, "programmatic-scroll": 0, "paging": 1, "back-swipe": 1, "drawer": 1}
DEFAULT_CLASSES: Path = Path(__file__).parent / "apps" / "motion-classes.json"


@dataclass
class Event:
    index: int
    step: str
    motion: str
    start_ms: float
    end_ms: float


def events(run: dict[str, Any], actions: list[dict[str, Any]], classes: dict[str, list[str]],
           duration_ms: float, latency_ms: float) -> list[Event]:
    """Each step's windows in video ms: its action's primary class, then its secondary class until the next action.
    Action times are when the device got the action; the recording shows its effect latency_ms later."""
    steps = [s for s in run["steps"] if s["action"] != "wait"]
    if len(steps) != len(actions):
        raise SystemExit(f"{len(steps)} steps but {len(actions)} timeline actions")
    out: list[Event] = []
    first = run["steps"][0]
    starts = [a["video_timestamp_start"] * 1000 + latency_ms for a in actions]
    if first["action"] == "wait" and starts:
        out.append(Event(0, first["name"], classes.get(first["name"], ["unknown"])[0], 0.0, starts[0] - NEXT_GUARD_MS))
    for i, (step, action) in enumerate(zip(steps, actions)):
        motion = classes.get(step["name"], ["unknown"])
        start = starts[i] - LEAD_MS
        stop = starts[i + 1] - NEXT_GUARD_MS if i + 1 < len(starts) else duration_ms
        primary_end = min(stop, action["video_timestamp_end"] * 1000 + latency_ms + PRIMARY_MS)
        out.append(Event(len(out), step["name"], motion[0], start, primary_end))
        if len(motion) > 1 and stop - primary_end >= MIN_SECONDARY_MS:
            out.append(Event(len(out), step["name"], motion[1], primary_end, stop))
    return out


def small(gray: np.ndarray, size: tuple[int, int], top_pt: float) -> np.ndarray:
    points = cv2.resize(gray, size, interpolation=cv2.INTER_AREA)
    return points[int(round(top_pt / SHRINK)):]


def decode_video(video: Path, size: tuple[int, int], top_pt: float) -> tuple[list[float], list[np.ndarray]]:
    capture = cv2.VideoCapture(str(video))
    if not capture.isOpened():
        raise SystemExit(f"cannot open {video}")
    times: list[float] = []
    frames: list[np.ndarray] = []
    while True:
        ok, frame = capture.read()
        if not ok:
            break
        times.append(float(capture.get(cv2.CAP_PROP_POS_MSEC)))
        frames.append(small(cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY), size, top_pt))
    capture.release()
    return times, frames


def activity(a: np.ndarray, b: np.ndarray) -> float:
    return float((cv2.absdiff(a, b) > PIXEL_DELTA).mean())


def align(logs: Path, actions: list[dict[str, Any]], times: list[float], frames: list[np.ndarray]) -> dict[str, Any]:
    """App-clock epoch of video time 0, by touches and video latency as score_run.py's touches+latency."""
    downs = sorted({t for t, phase, _, _ in touch_samples(logs) if phase == 0})
    action_starts = [a["video_timestamp_start"] * 1000 for a in actions]
    touch = fx.match_touch_offset(downs, action_starts)
    if touch is None:
        raise SystemExit("touches do not match the recording's actions")
    changed = [t for t, a, b in zip(times[1:], frames, frames[1:]) if activity(a, b) > MOVING_SHARE]
    frame_ms = float(np.median(np.diff(times)))
    latency = fx.estimate_video_latency([d - touch.video_start_epoch_ms for d in downs], changed, frame_ms)
    lag = latency.latency_ms or 0.0
    return {"base_epoch_ms": touch.video_start_epoch_ms, "latency_ms": round(lag, 1), "matched": touch.matched,
            "start_epoch_ms": touch.video_start_epoch_ms - lag}


def series(frames: list[np.ndarray], axis: int | None) -> dict[str, list[float]]:
    """Per-frame activity, progress from the first to the last moving frame, and content shift along axis."""
    act = [0.0] + [activity(a, b) for a, b in zip(frames, frames[1:])]
    moving = [i for i, v in enumerate(act) if v > MOVING_SHARE]
    progress: list[float] = []
    if moving:
        first, last = frames[max(0, moving[0] - 1)].astype(np.float32), frames[moving[-1]].astype(np.float32)
        for frame in frames:
            f = frame.astype(np.float32)
            a, b = float(np.abs(f - first).mean()), float(np.abs(f - last).mean())
            progress.append(a / (a + b) if a + b > 0 else 0.0)
    shift: list[float] = [0.0]
    response: list[float] = [1.0]
    if axis is not None:
        h, w = frames[0].shape
        band = (slice(int(h * 0.15), int(h * 0.85)), slice(None))
        hann = cv2.createHanningWindow((w, band[0].stop - band[0].start), cv2.CV_32F)
        for a, b, v in zip(frames, frames[1:], act[1:]):
            if v <= STILL_SHARE:
                shift.append(0.0)
                response.append(1.0)
                continue
            (dx, dy), r = cv2.phaseCorrelate(a[band].astype(np.float32), b[band].astype(np.float32), hann)
            shift.append(-(dy if axis == 0 else dx) * SHRINK)
            response.append(float(r))
    return {"activity": act, "progress": progress, "shift": shift, "response": response}


def half_time(times: list[float], progress: list[float]) -> float | None:
    for t, p in zip(times, progress):
        if p >= 0.5:
            return t
    return None


def compare(times: list[float], video: dict[str, list[float]], replay: dict[str, list[float]], axis: int | None) -> dict[str, Any]:
    va, ra = np.array(video["activity"]), np.array(replay["activity"])
    moving = va > MOVING_SHARE
    out: dict[str, Any] = {"video_moving_frames": int(moving.sum())}
    if not moving.any():
        return out
    replay_changed = bool((ra > STILL_SHARE).any())
    out["missing"] = not replay_changed
    out["held_share"] = round(float((ra[moving] <= STILL_SHARE).mean()), 4)
    out["replay_moving_frames"] = int((ra > STILL_SHARE).sum())
    t = np.array(times)
    dt = np.maximum(np.diff(t, prepend=t[0] - 1000 / 60), 1.0) / 1000.0
    if not replay_changed:
        out["relative_velocity_error"] = 1.0
        out["progress_error"] = None
    if replay_changed and video["progress"] and replay["progress"]:
        tv, tr = half_time(times, video["progress"]), half_time(times, replay["progress"])
        out["lag_ms"] = round(tr - tv) if tv is not None and tr is not None else None
        rate_v = np.diff(np.array(video["progress"]), prepend=video["progress"][0]) / dt
        rate_r = np.diff(np.array(replay["progress"]), prepend=replay["progress"][0]) / dt
        first, last = int(np.argmax(moving)), len(moving) - 1 - int(np.argmax(moving[::-1]))
        gap = np.abs(np.array(replay["progress"]) - np.array(video["progress"]))[first:last + 1]
        out["progress_error"] = round(float(gap.mean()), 4)
        error = float(np.median(np.abs(rate_r - rate_v)[moving]))
        out["progress_velocity_error"] = round(error, 3)
        scale = float(np.median(np.abs(rate_v)[moving]))
        out["relative_velocity_error"] = round(error / scale, 3) if scale > 0 else None
    if axis is not None:
        trusted = (np.array(video["response"]) >= MIN_RESPONSE) & (np.array(replay["response"]) >= MIN_RESPONSE) & moving
        if trusted.any():
            err = np.abs(np.array(replay["shift"]) - np.array(video["shift"])) / dt
            out["shift_velocity_error_p50"] = round(float(np.median(err[trusted])), 1)
            out["shift_velocity_error_p95"] = round(float(np.quantile(err[trusted], 0.95)), 1)
            out["video_travel_pt"] = round(float(np.sum(np.array(video["shift"])[trusted])), 1)
            out["replay_travel_pt"] = round(float(np.sum(np.array(replay["shift"])[trusted])), 1)
    return out


def render_replay(run_dir: Path, viewer: str, label: str, epochs: list[int], session_id: str,
                  frames_dir: Path | None, v1_bin: Path | None, v1_args: list[str]) -> dict[int, str]:
    if viewer == "v1":
        if v1_bin is None:
            raise SystemExit("--viewer v1 needs --v1-bin")
        frames_dir = run_dir / "eval" / "cache" / f"motion-audit-{label}"
        frames_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run(["node", str(v1_bin), "render", str(run_dir / "logs.jsonl"), "--output", str(frames_dir),
                        "--at", ",".join(map(str, epochs)), "--session", session_id, "--no-touches", *v1_args],
                       check=True, stdout=subprocess.DEVNULL)
    if viewer in ("v1", "frames"):
        if frames_dir is None:
            raise SystemExit("--viewer frames needs --frames-dir")
        index = json.loads((frames_dir / "frames.json").read_text())["frames"]
        return {round(f["timeMs"]): str(frames_dir / f["file"]) for f in index if f.get("file")}
    renders = run_dir / "eval" / "cache" / f"motion-audit-{label}"
    renders.mkdir(parents=True, exist_ok=True)
    (renders / "times.json").write_text(json.dumps(epochs))
    run_node([str(PLAYER_DIR / "render.js"), str(run_dir / "logs.jsonl"), str(renders), "--at-file",
              str(renders / "times.json"), "--no-touches", "--session", session_id, *(["--step"] if viewer == "step" else [])])
    rendered = json.loads((renders / "frames.json").read_text())["frames"]
    return {t: str(renders / f["file"]) for t, f in zip(epochs, rendered) if f.get("file")}


def video_side(run_dir: Path, run: dict[str, Any], actions: list[dict[str, Any]], classes: dict[str, list[str]],
               size: tuple[int, int], top_pt: float) -> dict[str, Any]:
    cache = run_dir / "eval" / "audit-video.json"
    if cache.exists():
        return json.loads(cache.read_text())
    times, frames = decode_video(run_dir / "recording.mp4", size, top_pt)
    alignment = align(run_dir / "logs.jsonl", actions, times, frames)
    out: dict[str, Any] = {"alignment": alignment, "events": []}
    for event in events(run, actions, classes, times[-1], alignment["latency_ms"]):
        idx = [i for i, t in enumerate(times) if event.start_ms <= t <= event.end_ms]
        if len(idx) < 4:
            continue
        s = series([frames[i] for i in idx], AXIS.get(event.motion))
        out["events"].append({"index": event.index, "step": event.step, "motion": event.motion,
                              "video_ms": [round(times[idx[0]]), round(times[idx[-1]])],
                              "epochs": [round(alignment["start_epoch_ms"] + times[i]) for i in idx], **s})
    cache.write_text(json.dumps(out))
    return out


def replay_session_id(logs: Path) -> str:
    """The session.id most replay records carry; run.json's session_id is the Revyl session."""
    counts: dict[str, int] = {}
    for line in logs.read_text().splitlines():
        if not line.strip():
            continue
        for resource in json.loads(line).get("resourceLogs", []):
            for scope in resource.get("scopeLogs", []):
                for record in scope.get("logRecords", []):
                    for attribute in record.get("attributes", []):
                        if attribute["key"] == "session.id":
                            sid = attribute["value"].get("stringValue", "")
                            counts[sid] = counts.get(sid, 0) + 1
    if not counts:
        raise SystemExit(f"no session.id in {logs}")
    return max(counts, key=lambda k: counts[k])


def audit(run_dir: Path, viewer: str, label: str, classes_path: Path, screens: Path | None, frames_dir: Path | None,
          v1_bin: Path | None, v1_args: list[str]) -> list[dict[str, Any]]:
    run = json.loads((run_dir / "run.json").read_text())
    scenario_classes = json.loads(classes_path.read_text())["scenarios"].get(run.get("scenario"))
    if scenario_classes is None:
        raise SystemExit(f"no motion classes for scenario {run.get('scenario')}")
    actions = json.loads((run_dir / "revyl" / "timeline.json").read_text())["actions"]
    width, height = run["viewport_points"]
    size = (int(round(width / SHRINK)), int(round(height / SHRINK)))
    top_pt = float(json.loads(screens.read_text()).get("ignore_top_pt", 54)) if screens else 54.0
    video = video_side(run_dir, run, actions, scenario_classes, size, top_pt)
    epochs = sorted({t for e in video["events"] for t in e["epochs"]})
    files = render_replay(run_dir, viewer, label, epochs, replay_session_id(run_dir / "logs.jsonl"), frames_dir,
                          v1_bin, v1_args)
    rows: list[dict[str, Any]] = []
    for e in video["events"]:
        paths = [files.get(t) for t in e["epochs"]]
        if any(p is None for p in paths):
            rows.append({"run_id": run_dir.name, "event": e["index"], "step": e["step"], "motion": e["motion"], "error": "unrendered"})
            continue
        replay_frames = [small(cv2.imread(p, cv2.IMREAD_GRAYSCALE), size, top_pt) for p in paths]
        replay = series(replay_frames, AXIS.get(e["motion"]))
        rows.append({"run_id": run_dir.name, "scenario": run["scenario"], "viewer": label, "event": e["index"],
                     "step": e["step"], "motion": e["motion"], "video_ms": e["video_ms"], "frames": len(paths),
                     **compare(e["epochs"], e, replay, AXIS.get(e["motion"]))})
    (run_dir / "eval" / f"audit-{label}.json").write_text(json.dumps({"alignment": video["alignment"], "events": rows}, indent=1) + "\n")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--viewer", choices=["step", "compose", "v1", "frames"], required=True)
    parser.add_argument("--label")
    parser.add_argument("--classes", type=Path, default=DEFAULT_CLASSES)
    parser.add_argument("--screens", type=Path)
    parser.add_argument("--v1-bin", type=Path)
    parser.add_argument("--v1-arg", action="append", default=[])
    parser.add_argument("--frames-dir", type=Path)
    args = parser.parse_args()
    rows = audit(args.run_dir, args.viewer, args.label or args.viewer, args.classes, args.screens, args.frames_dir,
                 args.v1_bin, args.v1_arg)
    for row in rows:
        print(json.dumps({k: row.get(k) for k in ("event", "motion", "step", "held_share", "missing", "lag_ms",
                                                    "relative_velocity_error", "shift_velocity_error_p50")}))


if __name__ == "__main__":
    main()
