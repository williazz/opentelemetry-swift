"""Text recall and screen agreement of the live player's frames, for replays whose text is not in wireframes.

    python eval/live_text.py <run_dir> --frames-dir <dir with frames.json> [--screens screens.json]

score_run.py reads the replay's text from wireframe strings, so a web view page that the live
<otel-session-replay> element plays from rrweb records scores no text there. This OCRs the frames that
eval/live_frames.mjs rendered (the latest at or before each sample's replay time) with score_run.py's
tesseract settings, and scores each of score_run.py's samples that has a replay frame: text recall and
precision of the replay's OCR tokens against the video's (the video OCR is score_run.py's cache), and
whether both frames classify to the same screen. Run score_run.py and live_frames.mjs first.
Writes eval/live-text.json (p50s over all scored samples and over still ones) and eval/live-text.csv.
"""
from __future__ import annotations

import argparse
import bisect
import csv
import json
from pathlib import Path
from typing import Any

import cv2

import fidelity as fx
from score_run import ocr_words, video_tokens


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--frames-dir", type=Path, required=True)
    parser.add_argument("--screens", type=Path, default=Path(__file__).resolve().parent / "screens.json")
    a = parser.parse_args()
    out = a.run_dir / "eval"
    config = json.loads(a.screens.read_text())
    ignore_top = float(config.get("ignore_top_pt", 0))
    summary = json.loads((out / "summary.json").read_text())
    vp_w = summary["viewport"]["width"]
    ocr_files = sorted((out / "cache").glob("ocr-*.json"), key=lambda p: p.stat().st_mtime)
    video_words = json.loads(ocr_files[-1].read_text())
    index = json.loads((a.frames_dir / "frames.json").read_text())["frames"]
    frame_times = [f["timeMs"] for f in index]
    ocr_cache: dict[str, list[str]] = {}

    def replay_tokens(path: str) -> list[str]:
        if path not in ocr_cache:
            width = cv2.imread(path, cv2.IMREAD_GRAYSCALE).shape[1]
            scale = width / vp_w
            ocr_cache[path] = video_tokens(ocr_words((path, scale, scale, ignore_top)))
        return ocr_cache[path]

    rows: list[dict[str, Any]] = []
    with open(out / "frames.csv") as fh:
        for row in csv.DictReader(fh):
            if not row["replay_index"]:
                continue
            i = bisect.bisect_right(frame_times, float(row["replay_time_ms"])) - 1
            if i < 0:
                continue
            path = str(a.frames_dir / index[i]["file"])
            v_tokens = video_tokens(video_words[int(row["sample"])])
            r_tokens = replay_tokens(path)
            recall, precision = fx.text_recall_precision(v_tokens, r_tokens)
            video_label = row["video_label"]
            replay_label = fx.classify_screen(r_tokens, config["screens"])[0]
            both_unknown = video_label == fx.UNKNOWN and replay_label == fx.UNKNOWN
            rows.append({"sample": int(row["sample"]), "video_pts_ms": row["video_pts_ms"], "replay_time_ms": row["replay_time_ms"],
                         "video_changing": int(row["video_changing"]), "video_label": video_label,
                         "live_label": replay_label, "label_agree": None if both_unknown else int(video_label == replay_label),
                         "n_ocr_tokens": len(set(v_tokens)), "n_live_tokens": len(set(r_tokens)),
                         "text_recall": recall, "text_precision": precision, "frame": index[i]["file"]})

    def p50(values: list[float | None]) -> float | None:
        kept = [v for v in values if v is not None]
        return round(fx.quantile(kept, 0.5), 4) if kept else None

    def agreement(group: list[dict[str, Any]]) -> float | None:
        agree = [r["label_agree"] for r in group if r["label_agree"] is not None]
        return round(sum(agree) / len(agree), 4) if agree else None

    still = [r for r in rows if not r["video_changing"]]
    per_screen = {label: {"n": len(g), "text_recall_p50": p50([r["text_recall"] for r in g]), "screen_agreement": agreement(g)}
                  for label, g in sorted(fx.group_by(rows, lambda r: r["video_label"]).items())}
    result = {"run_id": summary.get("run_id"), "samples": len(rows), "still_samples": len(still),
              "text_recall": p50([r["text_recall"] for r in rows]), "text_recall_still": p50([r["text_recall"] for r in still]),
              "text_precision": p50([r["text_precision"] for r in rows]),
              "screen_agreement": agreement(rows), "screen_agreement_still": agreement(still), "per_screen": per_screen}
    (out / "live-text.json").write_text(json.dumps(result, indent=1) + "\n")
    with open(out / "live-text.csv", "w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=list(rows[0].keys()) if rows else ["sample"])
        writer.writeheader()
        writer.writerows(rows)
    print(json.dumps({k: v for k, v in result.items() if k != "per_screen"}))


if __name__ == "__main__":
    main()
