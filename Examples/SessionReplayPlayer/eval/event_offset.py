"""Event offset on a real run: when the replay shows the change each recording onset makes.

    python eval/event_offset.py <run_dir> --screens <screens json> --v1-bin <otel-session-replay.mjs>

Reads every eval/sync-tour-<browser>[-<pass>].samples.json (live-sync.mjs --mode tour) of the run and writes
eval/sync-event-offset.json: per samples file, every onset with the scenario step it falls in (its named
transition), its pairing and offset, or the reason it has none.

An onset is a playing sample whose mean grey change exceeds 4 right after a quiet sample, outside a
disruption and in the same stretch of playback as that sample. The recording settles at the next quiet
sample within 1500 ms of app time. Over a grid of 8 pt cells (viewport points, status bar left out), the
region is the cells whose grey differs by more than 16 between the recording before the onset and once
settled, and between the settled recording and the replay frame shown 250 ms before the onset. Each
replay frame from then until 1500 ms after the recording settles is rendered on its own by the viewer.
The onset pairs with the first of them that closes a quarter or more of the replay's grey distance to the
settled recording over the region, so a later frame that only refines the same region never pairs. A
frame pairs with the first onset of its transition only; later ones are counted as repeats.

The offset is the live playback time from the recording's change to the first sample whose canvas shows
that frame or a later one, times the playback rate: 0 when it shows while the recording is still
changing, else the time before the onset or after the recording settles.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import tempfile
from pathlib import Path
from typing import Any

import cv2
import numpy as np

QUIET_CHANGE: float = 4.0
LOOK_BACK_MS: float = 250.0
LOOK_AHEAD_MS: float = 1500.0
DISRUPTION_SETTLE_MS: float = 500.0
CELL_PT: int = 8
CELL_DELTA: float = 16.0
MIN_REGION_CELLS: int = 4
MIN_PROGRESS_SHARE: float = 0.25


def grid(image_bgr: np.ndarray, viewport: dict[str, float], top_pt: float) -> np.ndarray:
    gray = cv2.cvtColor(image_bgr, cv2.COLOR_BGR2GRAY) if image_bgr.ndim == 3 else image_bgr
    points = cv2.resize(gray, (round(viewport["width"]), round(viewport["height"])), interpolation=cv2.INTER_AREA)[round(top_pt):]
    return cv2.resize(points, (points.shape[1] // CELL_PT, points.shape[0] // CELL_PT), interpolation=cv2.INTER_AREA).astype(np.float32)


def video_grids(video: Path, media_ms: set[float], viewport: dict[str, float], top_pt: float) -> dict[float, np.ndarray]:
    """The recording's frame at each media time, as presented: the last frame whose pts is at or before it."""
    wanted = sorted(media_ms)
    grids: dict[float, np.ndarray] = {}
    capture = cv2.VideoCapture(str(video))
    previous: np.ndarray | None = None
    i = 0
    while i < len(wanted):
        ok, frame = capture.read()
        if not ok:
            break
        pts = capture.get(cv2.CAP_PROP_POS_MSEC)
        if previous is not None and wanted[i] < pts - 0.5:
            presented = grid(previous, viewport, top_pt)
            while i < len(wanted) and wanted[i] < pts - 0.5:
                grids[wanted[i]] = presented
                i += 1
        previous = frame
    if previous is not None:
        presented = grid(previous, viewport, top_pt)
        grids.update({t: presented for t in wanted[i:]})
    capture.release()
    return grids


def replay_grids(run_dir: Path, session_id: str, v1_bin: Path, times: list[float], viewport: dict[str, float],
                 top_pt: float) -> list[np.ndarray | None]:
    with tempfile.TemporaryDirectory() as out:
        subprocess.run(["node", str(v1_bin), "render", str(run_dir / "logs.jsonl"), "--output", out, "--session", session_id,
                        "--at", ",".join(str(round(t)) for t in times), "--no-touches", "--tween-ms", "0"],
                       check=True, stdout=subprocess.DEVNULL)
        frames = json.loads((Path(out) / "frames.json").read_text())["frames"]
        return [grid(cv2.imread(str(Path(out) / f["file"])), viewport, top_pt) if f.get("file") else None for f in frames]


def find_onsets(raw: dict[str, Any]) -> list[dict[str, Any]]:
    marks = raw["marks"]
    disrupted = lambda wall: any(m["wall"] <= wall < m["endWall"] + DISRUPTION_SETTLE_MS for m in marks)
    segment = lambda wall: sum(m["wall"] <= wall for m in marks)
    samples = raw["samples"]
    playing = [s for s in samples if not s["paused"]]
    onsets = []
    for previous, s in zip(samples, samples[1:]):
        if s["paused"] or not (s.get("videoChange", 0) > QUIET_CHANGE and previous.get("videoChange", 0) <= QUIET_CHANGE):
            continue
        if disrupted(s["wall"]) or segment(previous["wall"]) != segment(s["wall"]):
            continue
        stretch = [p for p in playing if segment(p["wall"]) == segment(s["wall"])]
        ahead = [p for p in stretch if 0 < (p["wall"] - s["wall"]) * s["rate"] <= LOOK_AHEAD_MS]
        after = next((i for i, p in enumerate(ahead) if p.get("videoChange", 0) <= QUIET_CHANGE), None)
        reached = s if not after else ahead[after - 1]
        shown = [p for p in stretch if p.get("replayRange") and -LOOK_BACK_MS <= (p["wall"] - s["wall"]) * s["rate"]
                 and (p["wall"] - reached["wall"]) * s["rate"] <= LOOK_AHEAD_MS]
        onsets.append({"sample": s, "reached": reached, "before_ms": previous["mediaMs"],
                       "after_ms": None if after is None else ahead[after]["mediaMs"], "shown": shown})
    return onsets


def candidate_frames(raw: dict[str, Any], onset: dict[str, Any]) -> tuple[int, list[int]]:
    """The frame shown before the window, and the frames from LOOK_BACK_MS before the onset to LOOK_AHEAD_MS
    after the recording settles."""
    frame_times = raw["frameTimes"]
    start = raw["startMs"] + onset["sample"]["mediaMs"] - LOOK_BACK_MS
    end = raw["startMs"] + onset["reached"]["mediaMs"] + LOOK_AHEAD_MS
    first = max((k for k, f in enumerate(frame_times) if f <= start), default=0)
    return first, [k for k in range(first + 1, len(frame_times)) if frame_times[k] <= end]


def pair_onsets(raw: dict[str, Any], video: dict[float, np.ndarray], replay: dict[int, np.ndarray | None]) -> list[dict[str, Any]]:
    pairs: list[dict[str, Any]] = []
    paired_frames: set[int] = set()
    for onset in find_onsets(raw):
        s, reached = onset["sample"], onset["reached"]
        row: dict[str, Any] = {"media_ms": round(s["mediaMs"], 1), "settled_ms": round(reached["mediaMs"], 1)}
        pairs.append(row)
        if onset["after_ms"] is None:
            row["unmatched"] = "recording does not settle in the window"
            continue
        before, after = video.get(onset["before_ms"]), video.get(onset["after_ms"])
        if before is None or after is None:
            row["unmatched"] = "no recording frame"
            continue
        first, candidates = candidate_frames(raw, onset)
        if replay.get(first) is None or any(replay.get(k) is None for k in candidates):
            row["unmatched"] = "no replay frame"
            continue
        changed = np.abs(after - before) > CELL_DELTA
        if changed.sum() < MIN_REGION_CELLS:
            row["unmatched"] = "no region"
            continue
        region = changed & (np.abs(replay[first] - after) > CELL_DELTA)
        if region.sum() < MIN_REGION_CELLS:
            row["unmatched"] = "replay showed it before the window"
            continue
        distance = lambda k: float(np.abs(replay[k] - after)[region].mean())
        gap = distance(first)
        frame = next((k for k in candidates if gap - distance(k) >= MIN_PROGRESS_SHARE * gap), None)
        if frame is None:
            row["unmatched"] = "replay never makes this change in the window"
            continue
        row.update({"frame": frame, "frame_after_onset_ms": round(raw["frameTimes"][frame] - raw["startMs"] - s["mediaMs"], 1)})
        if frame in paired_frames:
            row["repeat"] = True
            continue
        live = next((p for p in onset["shown"] if p["replayRange"][1] >= frame), None)
        if live is None:
            row["unmatched"] = "frame not sampled live"
            continue
        paired_frames.add(frame)
        early, late = s["wall"] - live["wall"], live["wall"] - reached["wall"]
        row["offset_ms"] = round(max(early, late, 0) * s["rate"], 1)
    return pairs


def transition_names(run_dir: Path) -> list[tuple[float, str]]:
    """The scenario's steps by start time, each named "<index> <step name>": an onset belongs to the last step
    started before it, which names the same transition in every tour of the scenario."""
    run = json.loads((run_dir / "run.json").read_text())
    return [(step["t_epoch_ms"], f"{i:02d} {step['name']}") for i, step in enumerate(run["steps"])]


def score(run_dir: Path, screens: Path, v1_bin: Path) -> dict[str, Any]:
    summary = json.loads((run_dir / "eval" / "summary.json").read_text())
    viewport = summary["viewport"]
    top_pt = float(json.loads(screens.read_text()).get("ignore_top_pt", 0))
    raws = {p.name.removesuffix(".samples.json"): json.loads(p.read_text()) for p in sorted((run_dir / "eval").glob("sync-tour-*.samples.json"))}
    media_ms: set[float] = set()
    frames: set[int] = set()
    for raw in raws.values():
        for onset in find_onsets(raw):
            if onset["after_ms"] is not None:
                media_ms |= {onset["before_ms"], onset["after_ms"]}
                first, candidates = candidate_frames(raw, onset)
                frames |= {first, *candidates}
    video = video_grids(run_dir / "recording.mp4", media_ms, viewport, top_pt)
    frame_times = next(iter(raws.values()))["frameTimes"] if raws else []
    order = sorted(frames)
    replay = dict(zip(order, replay_grids(run_dir, summary["session_id"], v1_bin, [frame_times[k] for k in order], viewport, top_pt))) if order else {}
    steps = transition_names(run_dir)
    result: dict[str, Any] = {}
    for name, raw in raws.items():
        pairs = pair_onsets(raw, video, replay)
        for pair in pairs:
            t = raw["startMs"] + pair["media_ms"]
            pair["transition"] = next((step for start, step in reversed(steps) if start <= t), "start")
        result[name] = {"pairs_matched": sum("offset_ms" in p for p in pairs), "onsets": len(pairs),
                        "unmatched": sum("unmatched" in p for p in pairs), "repeats": sum(bool(p.get("repeat")) for p in pairs), "pairs": pairs}
    return result


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("run_dir", type=Path)
    p.add_argument("--screens", type=Path, required=True)
    p.add_argument("--v1-bin", type=Path, required=True)
    a = p.parse_args()
    (a.run_dir / "eval" / "sync-event-offset.json").write_text(json.dumps(score(a.run_dir, a.screens, a.v1_bin), indent=1) + "\n")


if __name__ == "__main__":
    main()
