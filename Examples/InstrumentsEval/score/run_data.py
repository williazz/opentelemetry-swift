# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""One recorded run: its xctrace tables, its OTLP output and the clock offset between them."""

import glob
import json
import os
import re
import statistics

import otlp
import xctrace_tables as X

EVAL_SUBSYSTEM = "io.opentelemetry.instruments-eval"
APP = "HackerNewsDemo"


def digits(text):
    return int(re.sub(r"\D", "", text or "") or 0)


class Run:
    def __init__(self, directory):
        self.dir = directory
        self.info = json.load(open(os.path.join(directory, "run.json")))
        self.id = os.path.basename(directory.rstrip("/"))
        self._tables = {}
        self.spans = otlp.spans(directory)
        self.logs = otlp.logs(directory)
        self.server = [json.loads(line) for line in open(os.path.join(directory, "server.jsonl"))] \
            if os.path.exists(os.path.join(directory, "server.jsonl")) else []
        self.footprint = [json.loads(line) for line in open(os.path.join(directory, "footprint.jsonl"))] \
            if os.path.exists(os.path.join(directory, "footprint.jsonl")) else []
        self.pid = self._pid()
        self._align()
        if not self.footprint and self.aligned:
            self.footprint = self._sysmon_footprint()

    # Tables -----------------------------------------------------------------------------------

    def table(self, schema):
        """Every exported table of a schema, merged, with duplicate rows dropped."""
        if schema not in self._tables:
            rows, seen = [], set()
            for path in sorted(glob.glob(os.path.join(self.dir, "tables", schema + ".xml.gz")) +
                               glob.glob(os.path.join(self.dir, "tables", schema + "-[0-9]*.xml.gz"))):
                for row in X.load(path):
                    key = tuple((k, (v.get("fmt") if v is not None else None), (v.text if v is not None else None))
                                for k, v in sorted(row.items()))
                    if key not in seen:
                        seen.add(key)
                        rows.append(row)
            self._tables[schema] = rows
        return self._tables[schema]

    def has_table(self, schema):
        """Whether the recording exported the schema at all, as opposed to exporting it empty."""
        return bool(glob.glob(os.path.join(self.dir, "tables", schema + ".xml.gz")))

    def is_app(self, row, column="process"):
        text = row.text(column) or ""
        if self.pid and "(%d)" % self.pid in text:
            return True
        return text.startswith(APP) and not self.pid

    def signposts(self):
        return self.table("os-signpost")

    def intervals(self):
        # xctrace 26 names the interval table os-signpost-interval, with the same columns.
        return self.table("OSSignpostIntervals") or self.table("os-signpost-interval")

    def eval_events(self, name):
        rows = [r for r in self.signposts() if r.text("subsystem") == EVAL_SUBSYSTEM and r.text("name") == name]
        if not rows:
            rows = [r for r in self.table("PointsOfInterestEvents")
                    if r.text("subsystem") == EVAL_SUBSYSTEM and r.text("name") == name]
        seen, out = set(), []
        for r in rows:
            key = (r.num("time"), r.text("message"))
            if key not in seen:
                seen.add(key)
                out.append(r)
        return sorted(out, key=lambda r: r.num("time"))

    def truths(self):
        """Injected events: (start_s, duration_s, {label fields})."""
        out = []
        seen = set()
        for r in self.intervals():
            if r.text("subsystem") == EVAL_SUBSYSTEM and r.text("name") == "truth":
                key = r.num("start")
                if key in seen:
                    continue
                seen.add(key)
                fields = dict(part.split("=", 1) for part in (r.text("start-message") or "").split() if "=" in part)
                out.append((r.num("start") / 1e9, r.num("duration") / 1e9, fields))
        return sorted(out, key=lambda t: t[0])

    def marks(self):
        return [(r.num("time") / 1e9, r.text("message") or "") for r in self.eval_events("mark")]

    # Clocks -----------------------------------------------------------------------------------

    def _align(self):
        offsets = [digits(r.text("message")) - r.num("time") for r in self.eval_events("sync")]
        self.sync_count = len(offsets)
        if offsets:
            self.offset_ns = statistics.median(offsets)
            self.sync_spread_ms = (max(offsets) - min(offsets)) / 1e6
        else:
            self.offset_ns = None
            self.sync_spread_ms = None

    def _sysmon_footprint(self):
        """On a device, phys_footprint comes from xctrace's Activity Monitor (sysmon-process, about 1 Hz),
        put on the wall clock so the memory scorers read it like `footprint` samples."""
        out = []
        for r in self.table("sysmon-process"):
            value = r.num("memory-physical-footprint")
            if value is None or not self.is_app(r):
                continue
            wall = int(r.num("time") + self.offset_ns)
            out.append({"pid": self.pid, "before_ns": wall, "after_ns": wall, "bytes": int(value), "source": "sysmon-process"})
        return out

    def t(self, wall_ns):
        """Wall-clock nanoseconds (OTel, server log) to seconds on the trace's time base."""
        return (wall_ns - self.offset_ns) / 1e9

    @property
    def aligned(self):
        return self.offset_ns is not None

    def window(self):
        """From the first sync to the `done` mark (or the end of the recording)."""
        syncs = self.eval_events("sync")
        start = syncs[0].num("time") / 1e9 if syncs else 0
        done = [t for t, m in self.marks() if m == "done"]
        end = done[0] if done else (self.info["record_ended_ns"] - self.info["record_started_ns"]) / 1e9
        return start, end

    def _pid(self):
        """The app process xctrace recorded; a run can also receive spans a previous launch left unsent."""
        recorded = {r.num("pid") for r in self.table("process-info") if (r.text("process-name") or "").startswith(APP)}
        stamped = sorted((item.get("end_ns") or item.get("time_ns") or 0, int(item["resource"]["process.pid"]))
                         for item in self.spans + self.logs if item["resource"].get("process.pid"))
        for _, pid in reversed(stamped):
            if pid in recorded:
                return pid
        if len(recorded) == 1:
            return recorded.pop()
        return stamped[-1][1] if stamped else None

    # OTel helpers -----------------------------------------------------------------------------

    def otel_spans(self, name=None, scope=None):
        return [s for s in self.spans if (name is None or s["name"] == name) and (scope is None or s["scope"] == scope)]

    def otel_logs(self, event=None):
        return [l for l in self.logs if event is None or l["event_name"] == event]
