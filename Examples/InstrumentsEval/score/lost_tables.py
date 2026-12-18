#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Audit mandatory truth even when every run lost the same table.

  score/lost_tables.py <runs> [<runs> ...]

Prints one line per void run; exits 1 if any. The full launcher gate also
checks planned rounds, OTLP batches and per-run detection denominators.
"""

import gzip
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import signals
from run_data import Run

EVENTS = ("os-signpost", "PointsOfInterestEvents")
INTERVALS = ("os-signpost-interval", "OSSignpostIntervals")
HANGS = ("potential-hangs",)
LAUNCH = {"launch-cold", "launch-warm", "bgfg"}


class InvalidEvidence(ValueError):
    """An input failure safe to include in the public verdict."""


def require(condition, reason):
    if not condition:
        raise InvalidEvidence(reason)


def check_exports(run):
    scenario = run.info["scenario"]
    groups = [INTERVALS, ("os-signpost",) if scenario in LAUNCH else EVENTS]
    if scenario in ("hang", "anr", "tour-on"):
        groups.append(HANGS)
    if scenario == "tour-on":
        groups.append(("time-profile",))
        if run.info["target"] == "device":
            groups.append(("sysmon-process",))
    directory = Path(run.dir) / "tables"
    for group in groups:
        parts = [entry for entry in run.info["tables"] if entry["schema"] in group]
        require(parts, f"no export recorded for {group[0]}")
        for entry in parts:
            filename = entry["file"]
            require(re.fullmatch(re.escape(entry["schema"]) + r"(?:-\d+)?\.xml\.gz", filename), "invalid export name")
            path = directory / filename
            require(path.is_file(), f"missing {filename}")
            with gzip.open(path) as f:
                require(f.read().count(b"<row") == entry["rows"], f"incomplete rows in {filename}")
        if not (group == HANGS and scenario == "tour-on"):
            require(sum(entry["rows"] for entry in parts) > 0, f"empty {group[0]}")


def check_truth(run):
    scenario = run.info["scenario"]
    check_exports(run)
    require(run.aligned and all(r.num("time") is not None and any(c.isdigit() for c in (r.text("message") or ""))
                                for r in run.eval_events("sync")),
            "missing sync")
    require(any(r.text("subsystem") == "OpenTelemetry" and r.text("name") == "Span"
                and r.num("start") is not None and r.num("duration") is not None for r in run.intervals()),
            "missing os-signpost-interval Span rows")
    if scenario in LAUNCH:
        require(signals._first_frame_end(run) is not None, "missing os-signpost first frame")
    if scenario in ("hang", "anr"):
        require(any(run.is_app(row) for row in run.table("potential-hangs")), "missing potential-hangs rows")
    if scenario != "tour-on":
        return
    start, end = run.window()
    require(sum(m == "done" for _, m in run.marks()) == 1 and 0 <= start < end, "invalid sync-to-done window")
    updates = [t for t in signals.app_updates(run) if start <= t < end]
    require(any(updates[i] - updates[i - 1] > 0.004 for i in range(1, len(updates))), "missing UIKit frame intervals")
    samples = [r for r in run.table("time-profile") if start <= r.num("time") / 1e9 < end
               and (run.is_app(r) or run.is_app(r, "thread"))]
    require(all((r.num("weight") or 0) > 0 for r in samples), "invalid time-profile weights")
    require(signals.main_thread_busy(run, start, end) > 0, "missing time-profile main-thread samples")
    if run.info["target"] == "device":
        require(any(run.is_app(r) and (r.num("memory-physical-footprint") or 0) > 0
                    and start <= r.num("time") / 1e9 < end for r in run.table("sysmon-process")),
                "missing sysmon-process footprint")
    if not run.table("potential-hangs"):
        path = Path(run.dir) / "tables" / "potential-hangs.xml.gz"
        require(path.is_file(), "missing potential-hangs")
        with gzip.open(path) as f:
            columns = {c.text for c in ET.parse(f).iter("mnemonic")}
        require({"process", "start", "duration"} <= columns, "missing potential-hangs schema")


def main():
    require(sys.argv[1:], "supply at least one runs directory")
    void = False
    for root in sys.argv[1:]:
        paths = sorted(Path(root).glob("r*-*"))
        if not paths:
            print("void: no runs")
            void = True
        for path in paths:
            try:
                check_truth(Run(str(path)))
            except (ValueError, OSError, EOFError, KeyError, TypeError, ET.ParseError) as error:
                print("void", path.name, error if isinstance(error, InvalidEvidence) else type(error).__name__)
                void = True
    sys.exit(1 if void else 0)


if __name__ == "__main__":
    main()
