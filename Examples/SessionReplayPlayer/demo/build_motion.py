"""Builds the motion audit demo data: per app, one run with its Revyl recording, replay logs and its scenario
steps as motion-class events, each scored by eval/motion_audit.py for every viewer.

    python demo/build_motion.py --run wikipedia=<run dir> ... --out <site dir> [--viewers step,v1,v1m=v1m2]
        [--models scroll,transition]

Each run directory needs logs.jsonl, run.json, recording.mp4, eval/audit-video.json and eval/audit-<viewer>.json
for each viewer; `key=label` scores the page's `key` viewer from audit-<label>.json. Writes data/motion.json and data/motion/<app>.jsonl, linking each recording.
"""
import argparse
import json
import os
import sys
from pathlib import Path
from typing import Any

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "eval"))
from motion_audit import replay_session_id  # noqa: E402

from build_h2h import link  # noqa: E402

MOVING_SHARE = 0.002
SCORE_KEYS = ("held_share", "missing", "lag_ms", "progress_error")


def events(run_dir: str, viewers: dict[str, str]) -> tuple[float, list[dict[str, Any]]]:
    video = json.load(open(os.path.join(run_dir, "eval", "audit-video.json")))
    scored = {v: {e["event"]: e for e in json.load(open(os.path.join(run_dir, "eval", f"audit-{label}.json")))["events"]}
              for v, label in viewers.items()}
    out = []
    for e in video["events"]:
        moving = [t for t, a in zip(e["epochs"], e["activity"]) if a > MOVING_SHARE]
        if not moving:
            continue
        scores = {v: {k: scored[v].get(e["index"], {}).get(k) for k in SCORE_KEYS} for v in viewers}
        out.append({"index": e["index"], "motion": e["motion"], "step": e["step"], "startMs": moving[0], "endMs": moving[-1],
                    "scores": scores})
    return video["alignment"]["start_epoch_ms"], out


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--run", action="append", required=True, help="app=run dir")
    parser.add_argument("--out", required=True)
    parser.add_argument("--viewers", default="step,v1,v1m")
    parser.add_argument("--models", default="scroll,transition")
    args = parser.parse_args()
    viewers = dict(v.split("=", 1) if "=" in v else (v, v) for v in args.viewers.split(","))
    data_dir = os.path.join(args.out, "data", "motion")
    os.makedirs(data_dir, exist_ok=True)
    runs = []
    for spec in args.run:
        app, run_dir = spec.split("=", 1)
        run = json.load(open(os.path.join(run_dir, "run.json")))
        start, evs = events(run_dir, viewers)
        logs = os.path.join(data_dir, f"{app}.jsonl")
        with open(os.path.join(run_dir, "logs.jsonl")) as src, open(logs, "w") as dst:
            dst.write(src.read())
        video = os.path.join(data_dir, f"{app}.mp4")
        link(os.path.join(run_dir, "recording.mp4"), video)
        runs.append({"app": app, "id": os.path.basename(run_dir.rstrip("/")), "label": f"{run.get('scenario')} · {run.get('arm')}",
                     "sessionId": replay_session_id(Path(run_dir) / "logs.jsonl"),
                     "logs": f"data/motion/{app}.jsonl", "video": f"data/motion/{app}.mp4", "videoStartEpochMs": start,
                     "events": evs})
    with open(os.path.join(args.out, "data", "motion.json"), "w") as handle:
        json.dump({"models": args.models.split(","), "viewers": viewers, "runs": runs}, handle, indent=1)
    print(f"wrote {len(runs)} runs, {sum(len(r['events']) for r in runs)} events")


if __name__ == "__main__":
    main()
