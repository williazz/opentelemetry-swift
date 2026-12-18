#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Offline replay through score.py, analyze.py and agent_equivalence.py.

    python3 score/replay_launcher.py [--baseline /path/to/3cc3ab38/Examples/InstrumentsEval]

Builds synthetic raw observations and a separate expected-input ledger. No device,
collector, package dependencies or saved recordings are needed.
"""

import argparse
import gzip
import json
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCENARIOS = ("launch-cold", "network", "nav", "hang", "tour-on")
BLOCKS = (100, 200, 240, 260, 300, 500, 1000, 2000)
APP = "HackerNewsDemo (42)"
NS = 10**9
EPOCH = 1700000000 * NS
SCOPE = "synthetic"
RESOURCE = {"service.name": {"stringValue": "fixture"}, "process.pid": {"intValue": "42"}}
ATTRS = {"ordinal": {"intValue": "1"}, "ok": {"boolValue": True}}


def signal(kind, name, count=1, **extra):
    return dict(kind=kind, name=name, scope=SCOPE, count=count, attributes=ATTRS, **extra)


def ledger(metrics=True):
    scenarios = {}
    for scenario in SCENARIOS:
        records = [signal("span", "app.start"), signal("log", "heartbeat"), signal("log", "tick", 2),
                   signal("log", "app.jank", sparse=True)]
        if metrics:
            records.append(signal("metric", "sample", metric={"kind": "gauge", "unit": "1", "point": {"asInt": "5"}}))
        detection = {"signpost": 1}
        if scenario == "hang":
            records.append(signal("span", "device.hang", 5))
            detection.update(signpost=6, hang=5)
        if scenario == "network":
            for i in range(18):
                attrs = {**ATTRS, "url.full": {"stringValue": f"/eval/bytes?i={i}"}}
                records.append({**signal("span", "HTTP GET"), "attributes": attrs})
            detection.update(signpost=19, http=18)
        if scenario == "launch-cold":
            detection["launch"] = 1
        scenarios[scenario] = {"batches": {"traces": 1, "logs": 1, "metrics": int(metrics)},
                               "signals": records, "detection": detection}
    return {"target": "device", "resource": {**RESOURCE, "process.pid": {"intValue": "$pid"}}, "scenarios": scenarios}


def table(path, name, columns, rows):
    node = ET.Element("node")
    schema = ET.SubElement(node, "schema")
    for column in columns.split():
        ET.SubElement(ET.SubElement(schema, "col"), "mnemonic").text = column
    for values in rows:
        row = ET.SubElement(node, "row")
        for value in values:
            ET.SubElement(row, "value").text = str(value)
    (path / "tables" / f"{name}.xml.gz").write_bytes(gzip.compress(ET.tostring(node)))


def attrs(fields):
    return [{"key": k, "value": v} for k, v in fields.items()]


def write_lines(path, rows):
    path.write_text("".join(json.dumps(r) + "\n" for r in rows))


def generate(path, arm, scenario, number, case):
    (path / "tables").mkdir(parents=True, exist_ok=True)
    candidate = arm == "launcher"
    mutate = candidate and scenario == "nav"
    duration_s = 16 if scenario == "tour-on" else 28
    app_scenario = {"launch-cold": "launch", "tour-on": "tour"}.get(scenario, scenario)
    info = {"round": number, "seq": number, "seed": number, "arm": "on", "agent_arm": arm, "target": "device",
            "measured": 1, "scenario": scenario, "app_scenario": app_scenario, "launched_pid": 42,
            "app_sha256": "a" * 64, "xctrace_status": 0, "record_started_ns": EPOCH, "record_ended_ns": EPOCH + duration_s * NS}
    events = [("io.opentelemetry.instruments-eval", "sync", NS, EPOCH + NS, "", APP),
              ("io.opentelemetry.instruments-eval", "mark", 15 * NS, "done", "", APP),
              ("com.apple.app_launch_measurement", "ApplicationFirstFramePresentation", NS, "", "End", APP)]
    table(path, "os-signpost", "subsystem name time message event-type process", events)
    intervals, hangs, spans, logs, server = [], [], [], [], []

    def span(name, start, duration, fields=ATTRS):
        spans.append({"name": name, "traceId": "a" * 32, "spanId": f"{len(spans) + 1:016x}", "attributes": attrs(fields),
                      "startTimeUnixNano": str(EPOCH + start), "endTimeUnixNano": str(EPOCH + start + duration)})
        intervals.append(("OpenTelemetry", "Span", start, duration, name))

    span("app.start", NS // 2, NS // 2)
    if scenario == "network":
        for i in range(18):
            server.append({"kind": "bytes", "i": str(i), "status": 200, "n": 1, "delay_ms": 0,
                           "received_ns": EPOCH + 2 * NS, "sent_ns": EPOCH + 3 * NS})
            span("HTTP GET", 2 * NS + i, NS, {**ATTRS, "url.full": {"stringValue": f"/eval/bytes?i={i}"}})
        if candidate and number == 1 and case == "recall":
            intervals.pop()
    if scenario == "hang":
        for i, ms in enumerate(BLOCKS):
            start, duration = (2 + 2 * i) * NS, ms * 10**6
            intervals.append(("io.opentelemetry.instruments-eval", "truth", start, duration, f"kind=hang ms={ms}"))
            if ms > 250:
                hangs.append((APP, start, duration))
                span("device.hang", start, duration)
    if scenario == "tour-on":
        main_ms = 140 if candidate and case == "main-share" else 100
        table(path, "time-profile", "process thread time weight",
              [(APP, "Main Thread", 2 * NS, main_ms * 10**6), (APP, "Worker", 3 * NS, 100 * 10**6)])
        table(path, "sysmon-process", "process time memory-physical-footprint", [(APP, 2 * NS, 32 * 2**20)])
        gaps = 0
        if case == "row-30":
            gaps = ([6, 5, 2, 5, 4, 4, 4, 5, 6, 6] if candidate else [8, 7, 5, 4, 6, 4, 5, 8, 5, 6])[number - 1]
        if case != "no-frames":
            for i in range(800):
                intervals.append(("com.apple.UIKit", "UpdateSequence", NS + (i + min(gaps, i)) * 16666667, 1, ""))
    if scenario in ("hang", "tour-on"):
        table(path, "potential-hangs", "process start duration", hangs)
    table(path, "os-signpost-interval", "subsystem name start duration start-message", intervals)
    info["tables"] = [{"schema": f.name.split(".xml")[0], "file": f.name,
                       "rows": gzip.decompress(f.read_bytes()).count(b"<row")} for f in (path / "tables").iterdir()]
    (path / "run.json").write_text(json.dumps(info))
    if case == "partial-table" and scenario == "network":
        table(path, "os-signpost-interval", "subsystem name start duration start-message", intervals[:-1])
    names = ["heartbeat", "tick", "tick"]
    if not (candidate and number == 10):
        names.append("app.jank")
    if mutate and case == "singleton" and number > 7:
        names.remove("heartbeat")
    if scenario == "nav" and case == "intermittent" and (candidate or number == 10):
        names = [n for n in names if n != "tick"]
    if mutate and case == "count" and number == 1:
        names.remove("tick")
    for i, name in enumerate(names):
        fields = ATTRS.copy()
        if mutate and number == 1 and i == 1:
            if case == "type":
                fields["ordinal"] = {"stringValue": "1"}
            if case == "value":
                fields["ok"] = {"boolValue": False}
            if case == "key":
                fields.pop("ok")
        logs.append({"eventName": name, "timeUnixNano": str(EPOCH + NS + i), "attributes": attrs(fields)})
    point = {"timeUnixNano": str(EPOCH + NS), "attributes": attrs(ATTRS), "asInt": "6" if mutate and case == "metric" else "5"}
    metrics = [{"name": "sample", "unit": "1", "gauge": {"dataPoints": [point]}}]
    for kind, field, records in (("Traces", "spans", spans), ("Logs", "logRecords", logs), ("Metrics", "metrics", metrics)):
        if kind == "Metrics" and case == "no-meter":
            continue
        group = "Spans" if kind == "Traces" else kind
        resource = RESOURCE.copy()
        if mutate and case == "resource" and kind == "Logs":
            resource["service.name"] = {"stringValue": "different"}
        scope = {"scope": {"name": SCOPE}, field: records}
        batch = {"resource" + group: [{"resource": {"attributes": attrs(resource)}, "scope" + group: [scope]}]}
        write_lines(path / f"otlp-{kind.lower()}.jsonl", [batch])
        size = 3000 if candidate and case == "payload" else 400
        server.append({"kind": "otlp", "path": f"/v1/{kind.lower()}", "bytes": size, "batch": 0, "attempt": 1,
                       "digest": kind, "status": 200, "received_ns": EPOCH + 10 * NS, "sent_ns": EPOCH + 10 * NS})
    write_lines(path / "server.jsonl", server)


def run(script, *args):
    return subprocess.run([sys.executable, script, *args], check=False, text=True, capture_output=True, timeout=60)


def replay(root, case, baseline):
    specs = []
    scripts = baseline / "score" if baseline else HERE
    expected = root / "ledger.json"
    expected.write_text(json.dumps(ledger(case != "no-meter"), indent=2))
    for arm in ("manual", "launcher"):
        runs, score = root / arm, root / (arm + "-score")
        for i in range(1, 11):
            for scenario in SCENARIOS:
                if case == "missing-scenario" and scenario == "nav":
                    continue
                path = runs / f"r{i:02d}-01-{scenario}"
                generate(path, arm, scenario, i, case)
                if case == "missing-batch" and scenario == "nav":
                    (path / "otlp-metrics.jsonl").unlink()
                    server = path / "server.jsonl"
                    server.write_text("".join(line for line in server.read_text().splitlines(True) if "metrics" not in line))
                if case == "missing-table" and scenario == "tour-on":
                    (path / "tables" / "potential-hangs.xml.gz").unlink()
                if case == "missing-collector" and scenario == "tour-on":
                    (path / "otlp-metrics.jsonl").unlink()
                if case == "empty-batch" and scenario == "nav":
                    write_lines(path / "otlp-logs.jsonl", [{"resourceLogs": []}])
                if case == "missing-run" and scenario == "nav" and i == 10:
                    (path / "run.json").unlink()
        run(scripts / "score.py", runs, "--out", score).check_returncode()
        run(scripts / "analyze.py", score).check_returncode()
        if case == "missing-detection":
            (score / "detection.csv").unlink()
        specs.extend(["--base" if arm == "manual" else "--arm", f"{arm}={runs}:{score}"])
    out = root / "out"
    args = [] if baseline or case == "no-ledger" else ["--ledger", expected]
    result = run(scripts / "agent_equivalence.py", *specs, *args, "--out", out)
    if result.returncode not in (0, 1) or result.stderr:
        raise RuntimeError(result.stderr)
    verdict, = json.loads((out / "agent-equivalence.json").read_text())
    if baseline:
        assert result.returncode == 0 and "R5_overhead" not in verdict, verdict
        assert all(verdict[k] for k in ("R1_signal_set", "R2_schema", "R3_counts", "R4_detection")), verdict
        print(case, "accepted R1–4; no R5")
    else:
        rule = CASES[case]
        assert verdict["pass"] == (rule is None) == (result.returncode == 0), verdict
        if rule:
            assert verdict[rule] is False, verdict
        print(case, ("INVALID" if rule == "valid" else rule) or "PASS", verdict.get("reason", ""), flush=True)
        if case in ("row-30", "main-share", "payload"):
            print({k: v for k, v in verdict["overhead"].items() if not v["pass"]})


CASES = {"healthy": None, "no-meter": None, "singleton": "R1_signal_set", "intermittent": "R1_signal_set",
         "type": "R2_schema", "value": "R2_schema", "key": "R2_schema", "resource": "R2_schema",
         "metric": "R2_schema", "count": "R3_counts", "recall": "R4_detection",
         "no-ledger": "valid", "missing-run": "valid", "empty-batch": "valid",
         "missing-scenario": "valid", "missing-table": "valid", "partial-table": "valid",
         "missing-batch": "valid", "missing-collector": "valid", "missing-detection": "valid", "no-frames": "valid",
         "main-share": "R5_overhead", "payload": "R5_overhead", "row-30": "R5_overhead"}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", type=Path)
    parser.add_argument("cases", nargs="*")
    options = parser.parse_args()
    for case in options.cases or CASES:
        with tempfile.TemporaryDirectory() as directory:
            replay(Path(directory), case, options.baseline)
