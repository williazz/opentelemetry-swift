"""Build the synthetic run fixture: a hand-written logs.jsonl, rendered by render.js, encoded as a
noisy half-scale 30 fps MP4 that starts at a known offset from run.json's declared start, with
touch markers and a Revyl-style revyl/timeline.json whose action times carry a known video latency
(the recording shows each change VIDEO_LATENCY_MS after the action time maps it).

    python eval/fixtures/make_fixture.py [out_dir] [--render-fps 20]   (default eval/fixtures/synthetic)

The default renders at 20 fps. At 4 fps the recording itself shows each replay change up to 250 ms
late (the next render tick), so no aligner can recover the offset within 100 ms; --render-fps 4
builds that variant to show the quantization.

Ground truth written to out_dir/truth.json: the offset score_run.py must recover.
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

EVAL_DIR: Path = Path(__file__).resolve().parent.parent
PLAYER_DIR: Path = EVAL_DIR.parent
T0_MS: int = 1_765_000_000_000
VIEWPORT: list[float] = [390, 844, 3]
SESSION_ID: str = "fixture-session-1"
VIDEO_TRUE_START_MS: int = T0_MS - 1000
DECLARED_START_ERROR_MS: int = -1350
VIDEO_LATENCY_MS: int = 800
TOUCH_LEAD_MS: int = 5
VIDEO_END_MS: int = T0_MS + 8000
VIDEO_SCALE: float = 0.5
NOISE_SIGMA: float = 4.0
NOISE_SEED: int = 7

Wireframe = dict[str, Any]


def text(wf_id: int, frame: list[float], value: str, size: float = 17, bold: bool = False,
         color: str | None = None, align: str | None = None) -> Wireframe:
    t: dict[str, Any] = {"v": value, "s": size}
    if bold:
        t["b"] = True
    if color:
        t["c"] = color
    if align:
        t["a"] = align
    return {"id": wf_id, "k": "t", "f": frame, "t": t}


def shape(wf_id: int, frame: list[float], bg: str, radius: float = 0) -> Wireframe:
    wf: Wireframe = {"id": wf_id, "k": "s", "f": frame, "bg": bg}
    if radius:
        wf["cr"] = radius
    return wf


def tab_bar(base_id: int) -> list[Wireframe]:
    return [shape(base_id, [0, 760, 390, 84], "f7f7f7"),
            shape(base_id + 1, [0, 760, 390, 1], "d1d1d6"),
            {"id": base_id + 2, "k": "i", "f": [50, 772, 30, 30], "lb": "icon", "bg": "0a84ff"},
            {"id": base_id + 3, "k": "i", "f": [180, 772, 30, 30], "lb": "icon"},
            {"id": base_id + 4, "k": "i", "f": [310, 772, 30, 30], "lb": "icon"}]


STORIES: list[tuple[str, str, str]] = [
    ("128", "Show HN: A tiny session replay player", "by dang • 3 hours ago • 25 comments"),
    ("342", "SQLite as an application file format", "by pg • 5 hours ago • 112 comments"),
    ("77", "Why OpenTelemetry logs carry replay frames", "by tptacek • 1 hour ago • 9 comments"),
    ("561", "The Unreasonable Effectiveness of Wireframes", "by patio11 • 8 hours ago • 203 comments"),
    ("19", "Ask HN: How do you test mobile apps?", "by jacquesm • 2 hours ago • 41 comments"),
]


def home_wireframes() -> list[Wireframe]:
    wfs: list[Wireframe] = [shape(1, [0, 0, 390, 844], "ffffff"),
                            text(2, [16, 60, 300, 40], "Hacker News", size=28, bold=True),
                            shape(3, [222, 64, 152, 32], "eeeeef", radius=8),
                            shape(4, [224, 66, 48, 28], "ffffff", radius=7),
                            text(5, [224, 66, 48, 28], "Top", size=13, align="c"),
                            text(6, [274, 66, 48, 28], "Best", size=13, align="c"),
                            text(7, [324, 66, 48, 28], "New", size=13, align="c")]
    for i, (score, title, byline) in enumerate(STORIES):
        top = 112 + i * 96
        base = 100 + i * 10
        wfs += [text(base, [12, top + 10, 40, 24], score, size=15, bold=True, color="ff6600", align="c"),
                text(base + 1, [60, top + 8, 314, 48], title, size=17, bold=True),
                text(base + 2, [60, top + 60, 314, 20], byline, size=13, color="8e8e93"),
                shape(base + 3, [60, top + 95, 330, 1], "d1d1d6")]
    return wfs + tab_bar(900)


SETTINGS_ROWS: list[tuple[str, list[tuple[str, str]]]] = [
    ("OTel Config", [("Service Name", "HackerNewsDemo"), ("Logs Endpoint", "localhost:4318/v1/logs")]),
    ("User Session", [("User Hash", "a91f03c2"), ("Session Expiry", "1800 seconds")]),
    ("Troubleshooting", [("Load Test", "Tap to configure"), ("Memory Test", "Tap to configure")]),
]


def settings_wireframes(scroll: float = 0) -> list[Wireframe]:
    wfs: list[Wireframe] = [shape(1, [0, 0, 390, 844], "f2f2f7"),
                            text(2, [16, 60 - scroll, 300, 44], "Settings", size=34, bold=True)]
    top = 124 - scroll
    for s, (header, rows) in enumerate(SETTINGS_ROWS):
        base = 200 + s * 20
        wfs.append(text(base, [32, top, 300, 20], header, size=13, color="6d6d72"))
        wfs.append(shape(base + 1, [16, top + 26, 358, 44 * len(rows)], "ffffff", radius=10))
        for r, (title, value) in enumerate(rows):
            y = top + 26 + r * 44
            wfs.append(text(base + 2 + r * 3, [32, y + 12, 150, 20], title, size=15))
            wfs.append(text(base + 3 + r * 3, [180, y + 12, 180, 20], value, size=15, color="0a84ff", align="r"))
            if r < len(rows) - 1:
                wfs.append(shape(base + 4 + r * 3, [32, y + 43.5, 342, 0.5], "c6c6c8"))
        top += 26 + 44 * len(rows) + 30
    return wfs + tab_bar(900)


def records() -> list[tuple[str, int, dict[str, Any]]]:
    first_home = home_wireframes()
    loading = text(160, [60, 600, 314, 30], "Loading more stories...", size=15, color="8e8e93", align="c")
    settings = settings_wireframes()
    scrolled = {wf["id"]: wf for wf in settings_wireframes(scroll=40)}
    moved = [{"id": wf["id"], "f": scrolled[wf["id"]]["f"]} for wf in settings if wf["f"] != scrolled[wf["id"]]["f"]]
    def touch(at: int, x: float, y: float) -> list[list[float]]:
        down = at - TOUCH_LEAD_MS
        return [[down, 0, x, y], [down + 80, 2, x, y]]

    return [
        ("session.replay.snapshot", T0_MS + 90,
         {"v": 1, "ts": T0_MS + 90, "vp": VIEWPORT, "scr": "HackerNewsViewController", "wf": first_home}),
        ("session.replay.mutation", T0_MS + 2165,
         {"v": 1, "ts": T0_MS + 2165, "rm": [143],
          "add": [[142, loading]],
          "up": [{"id": 101, "t": {"v": "Show HN: A tiny session replay player (2026)", "s": 17, "b": True}}],
          "tch": touch(T0_MS + 2165, 200, 600)}),
        ("session.replay.snapshot", T0_MS + 4710,
         {"v": 1, "ts": T0_MS + 4710, "vp": VIEWPORT, "scr": "SettingsHostingController", "wf": settings,
          "tch": touch(T0_MS + 4710, 195, 790)}),
        ("session.replay.mutation", T0_MS + 6040, {"v": 1, "ts": T0_MS + 6040, "up": moved, "tch": touch(T0_MS + 6040, 200, 500)}),
    ]


def otlp_line(event: str, time_ms: int, sequence: int, body: dict[str, Any]) -> str:
    record = {"timeUnixNano": str(time_ms * 1_000_000), "eventName": event,
              "attributes": [{"key": "session.id", "value": {"stringValue": SESSION_ID}},
                             {"key": "session.replay.sequence", "value": {"intValue": str(sequence)}}],
              "body": {"stringValue": json.dumps(body, separators=(",", ":"))}}
    request = {"resourceLogs": [{"resource": {"attributes": [
        {"key": "service.name", "value": {"stringValue": "HackerNewsDemo"}}]},
        "scopeLogs": [{"scope": {"name": "session-replay"}, "logRecords": [record]}]}]}
    return json.dumps(request, separators=(",", ":"))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("out_dir", nargs="?", type=Path, default=EVAL_DIR / "fixtures" / "synthetic")
    parser.add_argument("--render-fps", type=int, default=20)
    args = parser.parse_args()
    out_dir: Path = args.out_dir
    render_interval_ms = 1000 // args.render_fps
    out_dir.mkdir(parents=True, exist_ok=True)
    logs = out_dir / "logs.jsonl"
    logs.write_text("".join(otlp_line(e, t, i, b) + "\n" for i, (e, t, b) in enumerate(records())))

    times = list(range(VIDEO_TRUE_START_MS, VIDEO_END_MS + 1, render_interval_ms))
    rng = np.random.default_rng(NOISE_SEED)
    with tempfile.TemporaryDirectory() as tmp:
        renders, noisy = Path(tmp) / "renders", Path(tmp) / "noisy"
        noisy.mkdir()
        subprocess.run(["node", str(PLAYER_DIR / "render.js"), str(logs), str(renders), "--at",
                        ",".join(map(str, times)), "--scale", str(VIEWPORT[2]), "--no-touches"], check=True)
        index = json.loads((renders / "frames.json").read_text())["frames"]
        blank = np.full((int(VIEWPORT[1] * VIEWPORT[2]), int(VIEWPORT[0] * VIEWPORT[2]), 3), 0, np.uint8)
        for i, entry in enumerate(index):
            image = cv2.imread(str(renders / entry["file"])) if entry["file"] else blank
            size = (int(image.shape[1] * VIDEO_SCALE) // 2 * 2, int(image.shape[0] * VIDEO_SCALE) // 2 * 2)
            small = cv2.resize(image, size, interpolation=cv2.INTER_AREA)
            small = np.clip(small.astype(np.float32) + rng.normal(0, NOISE_SIGMA, small.shape), 0, 255).astype(np.uint8)
            cv2.imwrite(str(noisy / f"f{i:05d}.png"), small)
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", str(1000 // render_interval_ms),
                        "-i", str(noisy / "f%05d.png"), "-r", "30", "-c:v", "libx264", "-preset", "veryslow",
                        "-crf", "30", "-pix_fmt", "yuv420p", str(out_dir / "recording.mp4")], check=True)

    run = {"run_id": "synthetic-fixture-1", "arm": "replay", "study": "replay-fidelity-synthetic",
           "platform": "ios", "env": "local", "app": "HackerNewsDemo-fixture", "measured": 0,
           "video_start_epoch_ms": VIDEO_TRUE_START_MS + DECLARED_START_ERROR_MS,
           "steps": [{"t_epoch_ms": T0_MS, "action": "launch", "screen_label": "home"},
                     {"t_epoch_ms": T0_MS + 4600, "action": "tap settings tab", "screen_label": "settings"}]}
    (out_dir / "run.json").write_text(json.dumps(run, indent=1) + "\n")
    touch_anchor_ms = VIDEO_TRUE_START_MS + VIDEO_LATENCY_MS
    downs = [t[0] for _, _, body in records() for t in body.get("tch", []) if t[1] == 0]
    actions = [{"action_type": "tap", "video_timestamp_start": round((d - touch_anchor_ms) / 1000, 3)} for d in downs]
    actions.insert(1, {"action_type": "input", "video_timestamp_start": round((T0_MS + 3300 - touch_anchor_ms) / 1000, 3)})
    (out_dir / "revyl").mkdir(exist_ok=True)
    (out_dir / "revyl" / "timeline.json").write_text(json.dumps({"platform": "ios", "actions": actions}, indent=1) + "\n")
    truth = {"image_offset_vs_declared_ms": -DECLARED_START_ERROR_MS, "video_true_start_epoch_ms": VIDEO_TRUE_START_MS,
             "touch_anchor_v0_epoch_ms": touch_anchor_ms, "video_latency_ms": VIDEO_LATENCY_MS,
             "touch_to_pixel_lead_ms": TOUCH_LEAD_MS,
             "render_fps": args.render_fps, "video_scale": VIDEO_SCALE, "noise_sigma": NOISE_SIGMA,
             "replay_change_ms": [t for _, t, _ in records()]}
    (out_dir / "truth.json").write_text(json.dumps(truth, indent=1) + "\n")
    print(f"fixture -> {out_dir} ({sum(f.stat().st_size for f in out_dir.iterdir() if f.is_file())} bytes)")


if __name__ == "__main__":
    main()
