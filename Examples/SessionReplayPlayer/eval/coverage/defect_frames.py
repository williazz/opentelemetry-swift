#!/usr/bin/env python3
"""Renders recording | replay crops for the top defects, for the audit doc.

    python3 eval/coverage/defect_frames.py <agg dir>/defects.csv <runs root>... --v1-bin <bin> --top 20 --out <img dir>

For each of the top defects it takes the example variant (screen, state, region), picks the
content-arm run whose pixel diff for that region is the median, and writes
`<rank>-<component>-<defect>.png`: the recording crop left, the replay crop right, at 2x points,
with 16 pt of context around the region.
"""
import argparse
import csv
import json
import re
import statistics
import subprocess
import sys
from pathlib import Path

import cv2
import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from score_coverage import otlp_records, read_frames_at  # noqa: E402

CONTEXT = 16


def main():
    p = argparse.ArgumentParser()
    p.add_argument("defects", type=Path)
    p.add_argument("roots", nargs="+", type=Path)
    p.add_argument("--v1-bin", type=Path, required=True)
    p.add_argument("--top", type=int, default=20)
    p.add_argument("--out", type=Path, required=True)
    a = p.parse_args()
    a.out.mkdir(parents=True, exist_ok=True)
    regions = []
    for root in a.roots:
        for path in root.glob("*/eval/coverage-regions.csv"):
            for r in csv.DictReader(open(path)):
                r["_dir"] = str(path.parent.parent)
                regions.append(r)
    for d in list(csv.DictReader(open(a.defects)))[: a.top]:
        ex = json.loads(d["example"])
        want_private = d["defect"] == "masking-leak"
        rows = [r for r in regions if r["screen"] == ex["screen"] and r["state"] == ex["state"] and r["region"] == ex["region"]
                and (r["masking"] == "all") == want_private and r["pixel_diff"]]
        if not rows:
            continue
        rows.sort(key=lambda r: float(r["pixel_diff"]))
        r = rows[len(rows) // 2]
        run_dir = Path(r["_dir"])
        s = json.loads((run_dir / "eval" / "coverage-summary.json").read_text())
        events = [json.loads(b) for n, _, b in otlp_records(run_dir / "logs.jsonl") if n == "coverage.component" and b]
        settled = [e for e in events if e["phase"] == "settled" and e["screen"] == ex["screen"] and e["state"] == ex["state"]]
        enters = sorted(e["ts"] for e in events if e["phase"] == "enter")
        if not settled:
            continue
        t0 = settled[0]["ts"]
        t1 = next((t for t in enters if t > t0), t0 + 2500) - 300
        t = int((t0 + t1) / 2)
        vp = settled[0]["vp"]
        size = (int(round(vp[0])), int(round(vp[1])))
        tmp = a.out / ".render"
        tmp.mkdir(exist_ok=True)
        subprocess.run(["node", str(a.v1_bin), "render", str(run_dir / "logs.jsonl"), "--output", str(tmp), "--at", str(t),
                        "--session", s["session_id"], "--no-touches", "--scale", "2"], check=True, stdout=subprocess.DEVNULL)
        frame = json.loads((tmp / "frames.json").read_text())["frames"][0]
        rep = cv2.imread(str(tmp / frame["file"]))
        rec = read_frames_at(run_dir / "recording.mp4", [t - s["video_start_epoch_ms"] + s["latency_ms"]], (size[0] * 2, size[1] * 2))[0]
        if rec is None or rep is None:
            continue
        rep = cv2.resize(rep, (size[0] * 2, size[1] * 2))
        x, y, w, h = (float(r[k]) for k in ("x", "y", "w", "h"))
        x0, y0 = int(max(0, (x - CONTEXT) * 2)), int(max(0, (y - CONTEXT) * 2))
        x1, y1 = int(min(size[0] * 2, (x + w + CONTEXT) * 2)), int(min(size[1] * 2, (y + h + CONTEXT) * 2))
        a_img, b_img = rec[y0:y1, x0:x1].copy(), rep[y0:y1, x0:x1].copy()
        for img in (a_img, b_img):
            cv2.rectangle(img, (int((x - x0 / 2) * 2), int((y - y0 / 2) * 2)),
                          (int((x + w - x0 / 2) * 2), int((y + h - y0 / 2) * 2)), (0, 159, 230), 2)
        gap = np.full((a_img.shape[0], 8, 3), 255, np.uint8)
        out = np.hstack([a_img, gap, b_img])
        if out.shape[1] > 900:
            scale = 900 / out.shape[1]
            out = cv2.resize(out, (900, int(out.shape[0] * scale)), interpolation=cv2.INTER_AREA)
        name = re.sub(r"[^A-Za-z0-9.]+", "-", f"{int(d['rank']):02d}-{d['component']}-{d['defect']}").strip("-") + ".png"
        cv2.imwrite(str(a.out / name), out, [cv2.IMWRITE_PNG_COMPRESSION, 9])
        print(name, run_dir.name, r["pixel_diff"])


if __name__ == "__main__":
    main()
