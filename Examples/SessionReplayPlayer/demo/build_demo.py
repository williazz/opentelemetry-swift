"""Builds a static demo site from eval runs: the player, the side-by-side page and each run's logs and recording.

Each run is a directory written by drive/run.py and scored by eval/score_run.py. The site links recordings
instead of copying them unless --copy is given, so it stays small and is rebuilt rather than committed.
"""
import argparse
import json
import os
import shutil
from typing import Any

PLAYER_DIR: str = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PAGES: tuple[str, ...] = ("index.html", "compare.html", "replay-player.js")
LEGACY_EVENT_PREFIX: str = '"app.replay.'
EVENT_PREFIX: str = '"session.replay.'


def describe(run: dict[str, Any]) -> str:
    masking: str = run.get("masking", "?")
    images: str = run.get("images", "?")
    return f"{run['arm']}, text masking {masking}, images {images}, scenario {run.get('scenario', '?')}"


def build_run(runs_dir: str, out_dir: str, run_id: str, notes: dict[str, dict[str, str]], copy: bool) -> tuple[dict[str, Any], str]:
    source: str = os.path.join(runs_dir, run_id)
    target: str = os.path.join(out_dir, "data", run_id)
    os.makedirs(target, exist_ok=True)
    with open(os.path.join(source, "logs.jsonl")) as f:
        logs: str = f.read().replace(LEGACY_EVENT_PREFIX, EVENT_PREFIX)
    with open(os.path.join(target, "logs.jsonl"), "w") as f:
        f.write(logs)
    video: str = os.path.join(target, "recording.mp4")
    if os.path.lexists(video):
        os.remove(video)
    (shutil.copyfile if copy else os.symlink)(os.path.join(source, "recording.mp4"), video)
    with open(os.path.join(source, "run.json")) as f:
        run: dict[str, Any] = json.load(f)
    with open(os.path.join(source, "eval", "summary.json")) as f:
        summary: dict[str, Any] = json.load(f)
    note: dict[str, str] = notes.get(run_id, {})
    entry: dict[str, Any] = {
        "id": run_id,
        "label": f"{run_id}: {note.get('label', describe(run))}",
        "about": note.get("about", f"Build {run['build_version_id']}, {run.get('device_model')}, {run.get('os_version')}."),
        "sessionId": summary["session_id"],
        "logs": f"data/{run_id}/logs.jsonl",
        "video": f"data/{run_id}/recording.mp4",
        "videoStartEpochMs": summary["alignment"]["aligned_video_start_epoch_ms"],
    }
    return entry, logs.rstrip("\n")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs-dir", required=True, help="directory holding run directories from drive/run.py")
    parser.add_argument("--out", required=True, help="site directory to write")
    parser.add_argument("--notes", help='JSON file of {"<run id>": {"label": ..., "about": ...}}')
    parser.add_argument("--copy", action="store_true", help="copy recordings and pages instead of linking them")
    parser.add_argument("runs", nargs="+", help="run ids; the first is preselected in index.html")
    args = parser.parse_args()

    notes: dict[str, dict[str, str]] = {}
    if args.notes:
        with open(args.notes) as f:
            notes = json.load(f)
    os.makedirs(os.path.join(args.out, "data"), exist_ok=True)
    built: list[tuple[dict[str, Any], str]] = [build_run(args.runs_dir, args.out, r, notes, args.copy) for r in args.runs]
    with open(os.path.join(args.out, "data", "runs.json"), "w") as f:
        json.dump([entry for entry, _ in built], f, indent=1)
    with open(os.path.join(args.out, "data", "all.jsonl"), "w") as f:
        f.write("\n".join(logs for _, logs in built) + "\n")
    for page in PAGES:
        target: str = os.path.join(args.out, page)
        if os.path.lexists(target):
            os.remove(target)
        (shutil.copyfile if args.copy else os.symlink)(os.path.join(PLAYER_DIR, page), target)
    first: str = built[0][0]["sessionId"][:8].lower()
    print(f"index.html?src=data/all.jsonl&session={first}")
    print("compare.html?manifest=data/runs.json")


if __name__ == "__main__":
    main()
