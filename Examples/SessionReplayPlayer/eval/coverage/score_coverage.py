#!/usr/bin/env python3
"""Scores session replay per component region of the coverage app, against the Revyl recording.

    python3 eval/coverage/score_coverage.py <run_dir> --v1-bin <bundle>/bin/otel-session-replay.mjs [--ocr]

The coverage app logs `coverage.component` events: per tour state, the screen, the state and every
marked region in screen points. For each state this samples the settled window (from the `settled`
event to 300 ms before the next state's `enter`) every 250 ms, maps each app-clock time to the
recording with the touch anchor and video latency that score_run.py uses, renders the replay at
the same times with the v1 viewer's renderAt, and scores each region:

- pixel_diff: pixelmatch's share of differing pixels inside the region (primary).
- present: share of the region covered by replay wireframes that are not backgrounds (wireframes
  four times the region's area or larger); `wf_kinds` lists the kinds there, `placeholder_share`
  the share covered by `p` placeholders.
- ink_ratio: replay foreground pixels over recording foreground pixels in the region, where
  foreground is any pixel more than 40 levels from the region border's median colour.
- pos_err_pt, size_ratio, fg_iou: centre distance, area ratio and IoU of the two foreground
  bounding boxes (region grown by 12 pt).
- color_de: CIE76 distance between the mean Lab colours of the two foregrounds.
- ssim: grey SSIM of the two crops.
- motion_rec, motion_replay: share of consecutive samples where the crop changed (mean absolute
  grey difference over 3 levels), for animated components.
- text_recall (--ocr): share of recording OCR words (3+ characters, confidence 50+) that the replay
  shows, on the middle sample. Only words of the app's own strings count (fuzzy-matched at 0.8 against
  the words of the coverage app's Swift string literals, exactly for words of four letters or fewer),
  so OCR read off a curve or an icon is not text. A word counts as shown when the replay crop's OCR or a replay text wireframe in the region
  holds it (fuzzy at 0.8), so text drawn in a lighter colour than OCR reads is still text.
- invalid: replay records in the state that are not valid JSON (a non-finite frame written as
  `inf`); every viewer drops them.
- plaintext, masked, images: replay text wireframes in the region carrying plain text `t.v`,
  masked text `t.m`, and image wireframes with content, for the masking check.

Writes <run_dir>/eval/coverage-regions.csv (one row per state and region) and
<run_dir>/eval/coverage-summary.json (alignment).
"""
from __future__ import annotations

import argparse
import csv
import difflib
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

import cv2
import numpy as np
from skimage.metrics import structural_similarity

EVAL_DIR = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(EVAL_DIR))
import fidelity as fx  # noqa: E402
import pixel_diff  # noqa: E402
from score_run import read_video_samples, run_node  # noqa: E402

SAMPLE_STEP_MS = 250
TAIL_MS = 300
MARGIN_PT = 12
FG_DELTA = 40
BACKGROUND_FACTOR = 4.0
COLUMNS = ["run_id", "arm", "masking", "images", "screen", "family", "state", "si", "region", "component", "n",
           "x", "y", "w", "h", "pixel_diff", "present", "placeholder_share", "wf_kinds", "ink_ratio", "pos_err_pt",
           "size_ratio", "fg_iou", "color_de", "ssim", "motion_rec", "motion_replay", "text_recall", "rec_words",
           "replay_words", "plaintext", "masked", "images", "invalid"]


def otlp_records(path: Path):
    for line in path.read_text().splitlines():
        if not line.strip():
            continue
        request = json.loads(line)
        for rl in request.get("resourceLogs", []):
            for sl in rl.get("scopeLogs", []):
                for rec in sl.get("logRecords", []):
                    attrs = {a["key"]: next(iter(a.get("value", {}).values()), None) for a in rec.get("attributes", [])}
                    name = rec.get("eventName") or attrs.get("event.name")
                    body = rec.get("body", {}).get("stringValue")
                    attrs["_time_ms"] = int(rec.get("timeUnixNano", 0)) // 1_000_000
                    yield name, attrs, body


def run_session(path: Path, start_ms: float, end_ms: float) -> str | None:
    """The session whose replay records fall in the run's window. A receiver directory reused by a
    later run with the same id holds earlier sessions too."""
    times: dict[str, list[int]] = {}
    for name, attrs, _ in otlp_records(path):
        if name in ("session.replay.snapshot", "session.replay.mutation") and attrs.get("session.id"):
            times.setdefault(attrs["session.id"], []).append(attrs["_time_ms"])
    inside = {s: sum(start_ms <= t <= end_ms for t in ts) for s, ts in times.items()}
    best = max(inside, key=inside.get, default=None)
    return best if best is not None and inside[best] > 0 else None


def component_of(region: str) -> str:
    return region.split("#", 1)[0]


def mean_lab(img: np.ndarray, mask: np.ndarray) -> np.ndarray | None:
    if mask.sum() < 4:
        return None
    lab = cv2.cvtColor(img, cv2.COLOR_BGR2LAB).astype(np.float64)
    lab[..., 0] *= 100 / 255
    lab[..., 1:] -= 128
    return lab[mask].mean(axis=0)


def foreground(img: np.ndarray) -> np.ndarray:
    border = np.concatenate([img[0], img[-1], img[:, 0], img[:, -1]])
    bg = np.median(border, axis=0)
    return (np.abs(img.astype(np.int16) - bg.astype(np.int16)).max(axis=2) > FG_DELTA)


def bbox(mask: np.ndarray) -> tuple[float, float, float, float] | None:
    ys, xs = np.nonzero(mask)
    if len(xs) < 4:
        return None
    return float(xs.min()), float(ys.min()), float(xs.max() + 1), float(ys.max() + 1)


def iou(a, b) -> float:
    x0, y0, x1, y1 = max(a[0], b[0]), max(a[1], b[1]), min(a[2], b[2]), min(a[3], b[3])
    inter = max(0, x1 - x0) * max(0, y1 - y0)
    ua = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - inter
    return inter / ua if ua > 0 else 0.0


def crop(img: np.ndarray, r: tuple[float, float, float, float], margin: float = 0) -> np.ndarray | None:
    h, w = img.shape[:2]
    x0, y0 = int(max(0, np.floor(r[0] - margin))), int(max(0, np.floor(r[1] - margin)))
    x1, y1 = int(min(w, np.ceil(r[0] + r[2] + margin))), int(min(h, np.ceil(r[1] + r[3] + margin)))
    if x1 - x0 < 2 or y1 - y0 < 2:
        return None
    return img[y0:y1, x0:x1]


def ocr_words(img: np.ndarray, cache: Path) -> list[str]:
    import pytesseract
    key = hashlib.md5(img.tobytes() + str(img.shape).encode()).hexdigest()
    path = cache / f"{key}.json"
    if path.exists():
        return json.loads(path.read_text())
    big = cv2.resize(img, None, fx=3, fy=3, interpolation=cv2.INTER_CUBIC)
    data = pytesseract.image_to_data(cv2.cvtColor(big, cv2.COLOR_BGR2RGB), config="--psm 6",
                                     output_type=pytesseract.Output.DICT)
    words = [w.strip().lower() for w, c in zip(data["text"], data["conf"])
             if float(c) >= 50 and len(w.strip()) >= 3 and any(ch.isalnum() for ch in w)]
    path.write_text(json.dumps(words))
    return words


APP_SOURCES = EVAL_DIR.parents[1] / "SessionReplayCoverage"
_vocabulary: list[str] | None = None


def app_vocabulary() -> list[str]:
    global _vocabulary
    if _vocabulary is None:
        words: set[str] = set()
        for path in APP_SOURCES.rglob("*.swift"):
            for literal in re.findall(r'"((?:[^"\\\n]|\\.)*)"', path.read_text(errors="ignore")):
                words.update(w.lower() for w in re.findall(r"[A-Za-z0-9’']{3,}", literal))
        _vocabulary = sorted(words)
    return _vocabulary


def text_words(texts: list[str]) -> list[str]:
    return [w.lower() for t in texts for w in re.findall(r"[A-Za-z0-9’']{3,}", t)]


def recall(rec: list[str], rep: list[str], texts: list[str] = ()) -> float | None:
    vocabulary = app_vocabulary()
    rec = [w for w in rec if (w in vocabulary if len(w) <= 4
                              else difflib.get_close_matches(w, vocabulary, n=1, cutoff=0.8))]
    if not rec:
        return None
    shown = rep + text_words(list(texts))
    hit = sum(1 for w in rec if any(difflib.SequenceMatcher(None, w, r).ratio() >= 0.8 for r in shown))
    return hit / len(rec)


def wireframe_stats(frame: dict[str, Any] | None, r: tuple[float, float, float, float]) -> dict[str, Any]:
    out = {"present": 0.0, "placeholder_share": 0.0, "wf_kinds": "", "plaintext": 0, "masked": 0, "images": 0, "texts": []}
    if not frame or frame.get("index") is None:
        return out
    region_area = r[2] * r[3]
    if region_area <= 0:
        return out
    h = int(np.ceil(r[3])) + 1
    w = int(np.ceil(r[2])) + 1
    cover = np.zeros((h, w), bool)
    holder = np.zeros((h, w), bool)
    kinds = set()
    for wf in frame["wireframes"]:
        vis = wf.get("vis")
        if not vis:
            continue
        x0, y0 = max(vis[0], r[0]), max(vis[1], r[1])
        x1, y1 = min(vis[0] + vis[2], r[0] + r[2]), min(vis[1] + vis[3], r[1] + r[3])
        if x1 <= x0 or y1 <= y0:
            continue
        inside = (x1 - x0) * (y1 - y0) / max(1e-6, vis[2] * vis[3])
        if wf["k"] == "t" and inside >= 0.5 and wf.get("t"):
            if wf["t"].get("v"):
                out["plaintext"] += 1
                out["texts"].append(str(wf["t"]["v"]))
            elif wf["t"].get("m") is not None:
                out["masked"] += 1
        if wf["k"] == "i" and wf.get("im") and inside >= 0.5:
            out["images"] += 1
        if vis[2] * vis[3] >= BACKGROUND_FACTOR * region_area:
            continue
        kinds.add(wf["k"])
        sl = (slice(int(y0 - r[1]), int(np.ceil(y1 - r[1]))), slice(int(x0 - r[0]), int(np.ceil(x1 - r[0]))))
        cover[sl] = True
        if wf["k"] == "p":
            holder[sl] = True
    out["present"] = round(float(cover.mean()), 3)
    out["placeholder_share"] = round(float(holder.mean()), 3)
    out["wf_kinds"] = "".join(sorted(kinds))
    return out


def p50(values):
    values = [v for v in values if v is not None and not (isinstance(v, float) and np.isnan(v))]
    return round(float(np.median(values)), 4) if values else None


def read_frames_at(video: Path, pts_list: list[float], size: tuple[int, int]) -> list[np.ndarray | None]:
    order = sorted(range(len(pts_list)), key=lambda i: pts_list[i])
    out: list[np.ndarray | None] = [None] * len(pts_list)
    cap = cv2.VideoCapture(str(video))
    k = 0
    previous = None
    while k < len(order):
        ok, frame = cap.read()
        pts = float(cap.get(cv2.CAP_PROP_POS_MSEC)) if ok else float("inf")
        while k < len(order) and pts_list[order[k]] < pts:
            if previous is not None and pts_list[order[k]] >= 0:
                out[order[k]] = previous
            k += 1
        if not ok:
            break
        previous = cv2.resize(frame, size, interpolation=cv2.INTER_AREA)
    cap.release()
    return out


def score(run_dir: Path, v1_bin: Path, ocr: bool) -> dict[str, Any]:
    run = json.loads((run_dir / "run.json").read_text())
    out = run_dir / "eval"
    cache = out / "cache"
    (cache / "video").mkdir(parents=True, exist_ok=True)
    (cache / "ocr").mkdir(parents=True, exist_ok=True)
    events, touches, session_id, vp, invalid = [], [], None, None, []
    start_ms = run.get("start_requested_epoch_ms") or run.get("video_start_epoch_ms") or 0
    own = run_session(run_dir / "logs.jsonl", start_ms, run.get("end_epoch_ms") or float("inf"))
    for name, attrs, body in otlp_records(run_dir / "logs.jsonl"):
        if own and attrs.get("session.id") not in (None, own):
            continue
        if name == "coverage.component" and body:
            events.append(json.loads(body))
        elif name in ("session.replay.snapshot", "session.replay.mutation") and body:
            try:
                payload = json.loads(body)
            except json.JSONDecodeError:
                at = body.find("inf")
                invalid.append({"event": name, "time_ms": attrs["_time_ms"], "near": body[max(0, at - 80):at + 40]})
                continue
            session_id = attrs.get("session.id") or session_id
            touches += [t[0] for t in payload.get("tch", []) if t[1] == 0]
            if payload.get("vp"):
                vp = payload["vp"]
    if not events or vp is None:
        raise SystemExit(f"{run_dir}: no coverage events or no replay snapshot")
    vp_w, vp_h = int(round(vp[0])), int(round(vp[1]))
    events.sort(key=lambda e: e["ts"])

    samples, dtimes, dchanged, info = read_video_samples(run_dir / "recording.mp4", cache / "video", 1.0, 0.0, (vp_w, vp_h))
    actions = json.loads((run_dir / "revyl" / "timeline.json").read_text()).get("actions", [])
    action_starts = [a["video_timestamp_start"] * 1000 for a in actions if a.get("video_timestamp_start") is not None]
    downs = sorted(set(touches))
    touch = fx.match_touch_offset(downs, action_starts, tolerance_ms=60.0)
    if touch is None:
        raise SystemExit(f"{run_dir}: no touch alignment ({len(downs)} touches, {len(action_starts)} actions)")
    base = touch.video_start_epoch_ms
    frame_ms = float(np.median(np.diff(dtimes))) if len(dtimes) > 1 else 1000 / 60
    latency = fx.estimate_video_latency([d - base for d in downs], [t for t, c in zip(dtimes, dchanged) if c], frame_ms)
    lag = latency.latency_ms or 0.0

    enters = [e for e in events if e["phase"] == "enter"]
    states = []
    for e in events:
        if e["phase"] != "settled":
            continue
        later = [x["ts"] for x in enters if x["ts"] > e["ts"]]
        end = (later[0] if later else e["ts"] + 2500) - TAIL_MS
        times = list(range(e["ts"], int(end), SAMPLE_STEP_MS))
        if times:
            states.append((e, times))
    all_times = sorted({t for _, ts in states for t in ts})
    renders = cache / "v1"
    renders.mkdir(exist_ok=True)
    (renders / "times.txt").write_text(",".join(map(str, all_times)))
    subprocess.run(["node", str(v1_bin), "render", str(run_dir / "logs.jsonl"), "--output", str(renders), "--at",
                    ",".join(map(str, all_times)), "--session", session_id, "--no-touches", "--scale", "1"],
                   check=True, stdout=subprocess.DEVNULL)
    index = {round(f["timeMs"]): f.get("file") for f in json.loads((renders / "frames.json").read_text())["frames"]}
    wf_path = cache / "wireframes-at.json"
    run_node([str(EVAL_DIR / "wireframes.js"), str(run_dir / "logs.jsonl"), "--at", ",".join(map(str, all_times)),
              "--session", session_id, "--out", str(wf_path)])
    wf_at = {round(f["atMs"]): f for f in json.loads(wf_path.read_text())["frames"]}
    video = read_frames_at(run_dir / "recording.mp4", [t - base + lag for t in all_times], (vp_w, vp_h))
    video_at = dict(zip(all_times, video))

    def invalid_in(e):
        later = [x["ts"] for x in enters if x["ts"] > e["ts"]]
        start = max([x["ts"] for x in enters if x["ts"] <= e["ts"]], default=e["ts"])
        end = later[0] if later else float("inf")
        return sum(1 for r in invalid if start <= r["time_ms"] < end)

    rows = []
    for e, times in states:
        for region in e["regions"]:
            r = tuple(region["f"])
            per: dict[str, list] = {k: [] for k in ["pixel_diff", "ink_ratio", "pos_err_pt", "size_ratio", "fg_iou",
                                                     "color_de", "ssim"]}
            rec_crops, rep_crops = [], []
            for t in times:
                rec_img = video_at.get(t)
                file = index.get(t)
                if rec_img is None or not file:
                    continue
                rep_img = cv2.imread(str(renders / file))
                if rep_img is None:
                    continue
                if rep_img.shape[:2] != (vp_h, vp_w):
                    rep_img = cv2.resize(rep_img, (vp_w, vp_h), interpolation=cv2.INTER_AREA)
                a, b = crop(rec_img, r), crop(rep_img, r)
                if a is None or b is None:
                    continue
                rec_crops.append(a)
                rep_crops.append(b)
                d = pixel_diff.scores(cv2.cvtColor(a, cv2.COLOR_BGR2RGB), cv2.cvtColor(b, cv2.COLOR_BGR2RGB))
                per["pixel_diff"].append(d.get("pixel_diff"))
                ga, gb = cv2.cvtColor(a, cv2.COLOR_BGR2GRAY), cv2.cvtColor(b, cv2.COLOR_BGR2GRAY)
                if min(ga.shape) >= 7:
                    per["ssim"].append(float(structural_similarity(ga, gb, data_range=255)))
                A, B = crop(rec_img, r, MARGIN_PT), crop(rep_img, r, MARGIN_PT)
                fa, fb = foreground(A), foreground(B)
                per["ink_ratio"].append(float(fb.sum()) / fa.sum() if fa.sum() >= 4 else None)
                ba, bb = bbox(fa), bbox(fb)
                if ba and bb:
                    ca, cb = ((ba[0] + ba[2]) / 2, (ba[1] + ba[3]) / 2), ((bb[0] + bb[2]) / 2, (bb[1] + bb[3]) / 2)
                    per["pos_err_pt"].append(float(np.hypot(ca[0] - cb[0], ca[1] - cb[1])))
                    per["size_ratio"].append(((bb[2] - bb[0]) * (bb[3] - bb[1])) / max(1.0, (ba[2] - ba[0]) * (ba[3] - ba[1])))
                    per["fg_iou"].append(iou(ba, bb))
                la, lb = mean_lab(A, fa), mean_lab(B, fb)
                if la is not None and lb is not None:
                    per["color_de"].append(float(np.linalg.norm(la - lb)))
            if not rec_crops:
                continue

            def motion(crops):
                if len(crops) < 2:
                    return None
                ch = [float(np.abs(cv2.cvtColor(x, cv2.COLOR_BGR2GRAY).astype(np.int16)
                                   - cv2.cvtColor(y, cv2.COLOR_BGR2GRAY).astype(np.int16)).mean()) > 3
                      for x, y in zip(crops, crops[1:])]
                return round(sum(ch) / len(ch), 3)

            mid = len(times) // 2
            wf = wireframe_stats(wf_at.get(times[mid]), r)
            row = {"run_id": run.get("run_id"), "arm": run.get("arm"), "masking": run.get("masking"),
                   "images": run.get("images"), "screen": e["screen"], "family": e["family"], "state": e["state"],
                   "si": e["si"], "region": region["id"], "component": component_of(region["id"]), "n": len(rec_crops),
                   "x": r[0], "y": r[1], "w": r[2], "h": r[3], **{k: p50(v) for k, v in per.items()},
                   "motion_rec": motion(rec_crops), "motion_replay": motion(rep_crops),
                   "present": wf["present"], "placeholder_share": wf["placeholder_share"], "wf_kinds": wf["wf_kinds"]}
            row["plaintext"], row["masked"] = wf["plaintext"], wf["masked"]
            row["images"] = wf["images"]
            row["invalid"] = invalid_in(e)
            if ocr:
                k = len(rec_crops) // 2
                rw = ocr_words(rec_crops[k], cache / "ocr")
                pw = ocr_words(rep_crops[k], cache / "ocr")
                row["text_recall"] = recall(rw, pw, wf["texts"])
                row["rec_words"], row["replay_words"] = " ".join(rw)[:200], " ".join(pw)[:200]
            rows.append(row)
    with open(out / "coverage-regions.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=COLUMNS)
        w.writeheader()
        for row in rows:
            w.writerow({k: row.get(k) for k in COLUMNS})
    summary = {"run_id": run.get("run_id"), "session_id": session_id, "touches": len(downs),
               "touch_matched": touch.matched, "actions": touch.actions,
               "video_start_epoch_ms": base, "latency_ms": lag, "states": len(states), "rows": len(rows),
               "invalid_records": invalid}
    (out / "coverage-summary.json").write_text(json.dumps(summary, indent=1) + "\n")
    return summary


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("run_dir", type=Path, nargs="+")
    p.add_argument("--v1-bin", type=Path, required=True)
    p.add_argument("--ocr", action="store_true")
    a = p.parse_args()
    for run_dir in a.run_dir:
        print(json.dumps(score(run_dir, a.v1_bin, a.ocr)))


if __name__ == "__main__":
    main()
