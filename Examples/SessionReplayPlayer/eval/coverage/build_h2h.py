#!/usr/bin/env python3
"""Builds the h2h page's manifest for coverage tours: per tour, a content-arm run beside a
private-arm run, each recording played against its replay.

    python3 eval/coverage/build_h2h.py --pair uikit-a=<content run dir>,<private run dir> ... --out <site dir>

Run score_coverage.py on each run first (it writes the alignment). Copy h2h.html, pair-view.js
and v1/ into <site dir>, then open h2h.html?manifest=data/coverage.json.
"""
import argparse
import json
import os


def link(source: str, target: str) -> None:
    if os.path.lexists(target):
        os.remove(target)
    os.symlink(source, target)


def side(tour: str, arm: str, run_dir: str, out: str, label: str) -> dict:
    target = os.path.join(out, "data", "coverage", tour)
    os.makedirs(target, exist_ok=True)
    link(os.path.realpath(os.path.join(run_dir, "logs.jsonl")), os.path.join(target, f"{arm}.jsonl"))
    link(os.path.realpath(os.path.join(run_dir, "recording.mp4")), os.path.join(target, f"{arm}.mp4"))
    run = json.load(open(os.path.join(run_dir, "run.json")))
    s = json.load(open(os.path.join(run_dir, "eval", "coverage-summary.json")))
    base = s["video_start_epoch_ms"]
    actions = json.load(open(os.path.join(run_dir, "revyl", "timeline.json")))["actions"]
    taps = [base + a["video_timestamp_start"] * 1000 for a in actions if a.get("video_timestamp_start") is not None]
    return {"id": os.path.basename(run_dir.rstrip("/")), "arm": arm, "label": label, "sessionId": s["session_id"],
            "revylSessionId": run["session_id"], "logs": f"data/coverage/{tour}/{arm}.jsonl",
            "video": f"data/coverage/{tour}/{arm}.mp4", "videoStartEpochMs": base - s["latency_ms"],
            "endEpochMs": run["end_epoch_ms"], "taps": taps, "walks": [], "holes": [], "longestSdkGapMs": 0,
            "longestWalkGapMs": 0, "openAtMs": round(base)}


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--pair", action="append", required=True, metavar="TOUR=CONTENT_DIR,PRIVATE_DIR")
    p.add_argument("--title", action="append", default=[], metavar="TOUR=TITLE")
    p.add_argument("--out", required=True)
    a = p.parse_args()
    titles = dict(t.split("=", 1) for t in a.title)
    entries = []
    for spec in a.pair:
        tour, dirs = spec.split("=", 1)
        content, private = dirs.split(",")
        entries.append({"app": f"coverage-{tour}", "title": titles.get(tour, f"Coverage tour {tour}"),
                        "before": side(tour, "content", content, a.out, "content: text and images captured"),
                        "after": side(tour, "private", private, a.out, "private: default masking")})
    os.makedirs(os.path.join(a.out, "data"), exist_ok=True)
    json.dump(entries, open(os.path.join(a.out, "data", "coverage.json"), "w"), indent=1)
    print(len(entries), "tours")


if __name__ == "__main__":
    main()
