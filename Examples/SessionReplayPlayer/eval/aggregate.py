#!/usr/bin/env python3
"""Collect scored runs into the benchmark-report long format.

    python eval/aggregate.py <runs_root> [--out DIR]

Finds every <run_dir>/eval/summary.json under runs_root and writes, to --out (default runs_root):
runs.csv (one row per run per metric per screen label, the benchmark-report schema with the metric
and screen label as the phase id "<metric>.<label>"), phases.csv (the phase key) and master.csv
(per cell: n, p50, p90, min, max, SD and the order-statistic p50 CI; never a mean).
"""

from __future__ import annotations

import argparse
import csv
import json
import statistics
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import fidelity as fx

RUN_COLUMNS: list[str] = [
    "run_id", "study", "platform", "vendor", "env", "region", "app", "app_size_mb", "phase", "value_s", "ok",
    "failure_reason", "started_at", "recording_url", "drive_copy", "trace_id", "client_rtt_ms", "round_trips",
    "start_path", "measured", "seq", "metric", "screen_label", "unit", "n_frames", "arm",
]
MASTER_COLUMNS: list[str] = ["Study", "Platform", "Vendor", "Env", "App", "Phase", "n", "Failures", "p50", "p90", "Min",
                             "Max", "SD", "p50 CI low", "p50 CI high", "CI level", "Unit"]
CELL: tuple[str, ...] = ("study", "platform", "vendor", "env", "app")
DECIMALS: dict[str, int] = {"s": 2, "ratio": 3, "count": 1, "bytes/min": 0, "ms/min": 1, "ms": 2, "%": 1, "share": 4}


@dataclass(frozen=True)
class Metric:
    name: str
    unit: str
    title: str
    meaning: str
    per_screen: bool


FRAME_METRICS: list[Metric] = [
    Metric("mean_best_iou", "ratio", "Layout IoU", "Per frame, the mean over replay boxes of the best IoU with a box detected in the video", True),
    Metric("recall_iou50", "ratio", "Layout recall", "Per frame, the share of replay boxes matched by a detected box at IoU 0.5", True),
    Metric("precision_iou50", "ratio", "Layout precision", "Per frame, the share of detected boxes matched by a replay box at IoU 0.5", True),
    Metric("text_label_frame_iou", "ratio", "Text IoU on label frames", "Per frame, the mean IoU of each text wireframe's whole frame with the OCR words inside it", True),
    Metric("text_recall", "ratio", "Text recall", "Per frame, the share of OCR tokens found in the replay's visible text", True),
    Metric("text_precision", "ratio", "Text precision", "Per frame, the share of replay tokens found by OCR in the video", True),
    Metric("ssim_gray", "ratio", "SSIM, grayscale", "Per frame, SSIM of the grayscale video frame and replay render at 1x points", True),
    Metric("ssim_edges", "ratio", "SSIM, wireframe form", "Per frame, SSIM of blurred edge maps of the video frame and replay render", True),
]
RUN_METRICS: list[Metric] = [
    Metric("screen_agreement", "ratio", "Screen identity agreement", "Share of frames whose video and replay screen labels agree, frames unknown on both sides left out", True),
    Metric("lag_s", "s", "Screen change lag", "Replay time minus video time of each screen-label change into the label, aligned clock", True),
    Metric("lag_declared_s", "s", "Screen change lag, unaligned", "lag_s plus the alignment offset: the lag against the touch-derived or declared video start", True),
    Metric("align_image_offset_s", "s", "Image alignment offset", "Image-similarity offset relative to the alignment base (touches when matched)", False),
    Metric("align_prominence", "ratio", "Image alignment prominence", "Peak minus median of the image-similarity curve", False),
    Metric("touch_residual_ms", "ms", "Touch alignment residual", "Median absolute residual of matched touch-action pairs", False),
    Metric("missing_in_replay", "count", "Video changes missing in replay", "Video change bursts with no replay change within 500 ms", False),
    Metric("missing_in_video", "count", "Replay changes missing in video", "Replay render changes with no video change within 500 ms", False),
    Metric("video_change_events", "count", "Video change bursts", "Video change bursts in the recording", False),
    Metric("replay_body_bytes_per_min", "bytes/min", "Replay body bytes", "Uncompressed replay log bodies per minute of the run window", False),
    Metric("replay_body_gzip_bytes_per_min", "bytes/min", "Replay body bytes, gzip", "Gzip of the concatenated replay bodies per minute", False),
    Metric("logs_wire_bytes_per_min", "bytes/min", "Log wire bytes", "OTLP /v1/logs request bytes on the wire per minute, all logs", False),
    Metric("main_thread_ms_per_min", "ms/min", "Main-thread time", "Replay main-thread time per minute, from the st counters", False),
    Metric("main_thread_ms_per_walk", "ms", "Main-thread time per walk", "Replay main-thread time per view-tree walk", False),
    Metric("app_cpu_percent_p50", "%", "App CPU", "Median app CPU percent over perf.jsonl samples", False),
    Metric("recording_bytes_per_min", "bytes/min", "Recording bytes", "recording.mp4 bytes per minute of video", False),
]


def read_frames(path: Path) -> list[dict[str, str]]:
    return list(csv.DictReader(open(path, newline=""))) if path.exists() else []


def number(value: str | None) -> float | None:
    return float(value) if value not in (None, "") else None


def per_run_values(summary: dict[str, Any], frames: list[dict[str, str]]) -> list[tuple[Metric, str, float | None, int]]:
    """(metric, screen label, per-run value, frames behind it): the p50 over the run's frames for
    frame metrics, grouped by the video's screen label, plus run-level values under "all"."""
    out: list[tuple[Metric, str, float | None, int]] = []
    scored = [f for f in frames if f.get("replay_index")]
    groups = {"all": scored, **fx.group_by(scored, lambda f: f["video_label"])}
    for label, group in sorted(groups.items()):
        for metric in FRAME_METRICS:
            values = [v for f in group if (v := number(f.get(metric.name))) is not None]
            out.append((metric, label, fx.quantile(values, 0.5) if values else None, len(values)))
        agree = [int(f["label_agree"]) for f in group if f.get("label_agree") not in (None, "")]
        out.append((RUN_METRICS[0], label, sum(agree) / len(agree) if agree else None, len(agree)))
    events = summary.get("lag", {}).get("events", [])
    for key, metric in (("lag_ms", RUN_METRICS[1]), ("lag_declared_ms", RUN_METRICS[2])):
        by_label = fx.group_by(events, lambda e: e["to"])
        for label, group in sorted({"all": events, **by_label}.items()):
            values = [e[key] / 1000 for e in group if e.get(key) is not None]
            out.append((metric, label, fx.quantile(values, 0.5) if values else None, len(values)))
    alignment, missing, cost = summary.get("alignment", {}), summary.get("missing", {}), summary.get("cost", {})
    image, touch = alignment.get("image") or {}, alignment.get("touches") or {}
    run_level: dict[str, float | None] = {
        "align_image_offset_s": image["offset_ms"] / 1000 if "offset_ms" in image else None,
        "align_prominence": image.get("prominence"),
        "touch_residual_ms": touch.get("residual_ms_p50"),
        "missing_in_replay": missing.get("missing_in_replay"),
        "missing_in_video": missing.get("missing_in_video"),
        "video_change_events": missing.get("video_change_events"),
        "replay_body_bytes_per_min": cost.get("replay_body_bytes_per_min_total"),
        "replay_body_gzip_bytes_per_min": cost.get("replay_body_gzip_bytes_per_min"),
        "logs_wire_bytes_per_min": cost.get("v1_logs_wire_bytes_per_min"),
        "main_thread_ms_per_min": cost.get("main_thread_ms_per_min"),
        "main_thread_ms_per_walk": cost.get("main_thread_ms_per_walk"),
        "app_cpu_percent_p50": (cost.get("app_cpu_percent") or {}).get("p50"),
        "recording_bytes_per_min": cost.get("recording_bytes_per_min"),
    }
    for metric in RUN_METRICS[3:]:
        out.append((metric, "all", run_level[metric.name], 0))
    return out


def run_rows(run_dir: Path) -> list[dict[str, Any]]:
    run = json.loads((run_dir / "run.json").read_text())
    summary = json.loads((run_dir / "eval" / "summary.json").read_text())
    frames = read_frames(run_dir / "eval" / "frames.csv")
    arm = run.get("arm", "")
    scored = summary.get("status") == "ok"
    ok = scored or arm == "off"
    session = run.get("session_id")
    base = {
        "run_id": run.get("run_id", run_dir.name), "study": run.get("study") or f"replay-fidelity-{arm}",
        "platform": run.get("platform", "ios"), "vendor": run.get("vendor", "Revyl"), "env": run.get("env", "unrecorded"),
        "region": run.get("region", "unrecorded"), "app": run.get("app", "HackerNewsDemo"),
        "app_size_mb": run.get("app_size_mb", ""), "ok": int(ok),
        "failure_reason": "" if ok else f"scoring: {summary.get('status')}",
        "started_at": run.get("started_at", ""),
        "recording_url": run.get("recording_url") or (f"https://app.revyl.ai/sessions/{session}" if session else ""),
        "drive_copy": run.get("drive_copy", ""), "trace_id": run.get("trace_id", ""),
        "client_rtt_ms": run.get("client_rtt_ms", ""), "round_trips": run.get("round_trips", ""),
        "start_path": run.get("start_path", ""), "measured": int(run.get("measured", 1)), "seq": run.get("seq", ""),
        "arm": arm,
    }
    rows = []
    cost_only = {m.name for m in RUN_METRICS if m.unit in ("bytes/min", "ms/min", "%") or m.name == "main_thread_ms_per_walk"}
    for metric, label, value, n in per_run_values(summary, frames):
        if not scored and arm == "off" and metric.name not in cost_only:
            continue
        rows.append({**base, "phase": f"{metric.name}.{label}", "metric": metric.name, "screen_label": label,
                     "unit": metric.unit, "value_s": "" if value is None else f"{value:.6g}", "n_frames": n})
    return rows


def fmt(value: float | None, unit: str) -> str:
    return "" if value is None else f"{value:.{DECIMALS.get(unit, 3)}f}"


def master_rows(rows: list[dict[str, Any]]) -> list[list[str]]:
    measured = [r for r in rows if int(r["measured"]) == 1]
    failed_runs: dict[tuple[str, ...], set[str]] = {}
    values: dict[tuple[str, ...], list[float]] = {}
    units: dict[str, str] = {}
    for r in measured:
        cell = tuple(str(r[k]) for k in CELL)
        if int(r["ok"]) != 1:
            failed_runs.setdefault(cell, set()).add(r["run_id"])
        elif r["value_s"] != "":
            values.setdefault(cell + (r["phase"],), []).append(float(r["value_s"]))
        units[r["phase"]] = r["unit"]
    out = []
    for key in sorted(values):
        v = values[key]
        unit = units[key[-1]]
        lo, hi, conf = fx.median_ci(v)
        out.append([*key, str(len(v)), str(len(failed_runs.get(key[:5], ()))), fmt(fx.quantile(v, 0.5), unit),
                    fmt(fx.quantile(v, 0.9), unit), fmt(min(v), unit), fmt(max(v), unit),
                    fmt(statistics.stdev(v) if len(v) > 1 else None, unit), fmt(lo, unit), fmt(hi, unit),
                    f"{conf * 100:.1f}%" if conf else "no CI (n < 6)", unit])
    return out


def phase_rows(rows: list[dict[str, Any]]) -> list[list[str]]:
    metrics = {m.name: m for m in FRAME_METRICS + RUN_METRICS}
    studies: dict[str, set[str]] = {}
    for r in rows:
        studies.setdefault(r["phase"], set()).add(r["study"])
    out = []
    for phase in sorted(studies):
        name, _, label = phase.partition(".")
        m = metrics[name]
        screen = "all screens" if label == "all" else f"screen {label}"
        out.append([phase, f"{m.title}, {screen}", f"{m.meaning} ({m.unit}).",
                    "first scored video sample", "last scored video sample", " ".join(sorted(studies[phase]))])
    return out


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("runs_root", type=Path)
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    out = args.out or args.runs_root
    out.mkdir(parents=True, exist_ok=True)
    run_dirs = sorted({p.parent.parent for p in args.runs_root.rglob("eval/summary.json")})
    rows = [row for run_dir in run_dirs for row in run_rows(run_dir)]
    with open(out / "runs.csv", "w", newline="") as fh:
        writer = csv.DictWriter(fh, RUN_COLUMNS, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    with open(out / "phases.csv", "w", newline="") as fh:
        writer = csv.writer(fh, lineterminator="\n")
        writer.writerow(["id", "name", "user_experience", "starts", "ends", "studies"])
        writer.writerows(phase_rows(rows))
    with open(out / "master.csv", "w", newline="") as fh:
        writer = csv.writer(fh, lineterminator="\n")
        writer.writerow(MASTER_COLUMNS)
        writer.writerows(master_rows(rows))
    print(f"{len(run_dirs)} runs, {len(rows)} rows -> {out / 'runs.csv'}, {out / 'master.csv'}, {out / 'phases.csv'}")


if __name__ == "__main__":
    main()
