# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Read an independently frozen launcher contract and reconcile the raw OTLP evidence.

See replay_launcher.ledger() for a complete synthetic example. Counts are exact
per run; a zero metric batch count explicitly disables metrics. List every
record variant with its count, scope, OTLP-typed attributes, and (for metrics)
aggregation metadata and point fields except timestamps. An observed field can
vary only where the ledger says {"volatile": "intValue"} (or another wire type).
Use {"intValue": "$pid"} for the measured process. Only explicitly sparse
app.jank and device.jitter logs may be absent. Never infer plans from the runs.
"""

import collections
import json
import math
from pathlib import Path

from lost_tables import require

DEVICE = {"launch-cold", "hang", "nav", "network", "tour-on"}
SIMULATOR = DEVICE | {"launch-warm", "anr", "jitter", "retry", "cpu", "memory", "signpost", "crash", "bgfg"}
ROUNDS = {"device": 10, "simulator": 3}
STREAMS = {"traces": ("Spans", "spans", "span"), "logs": ("Logs", "logRecords", "log"),
           "metrics": ("Metrics", "metrics", "metric")}
AGGREGATIONS = {"gauge", "sum", "histogram", "exponentialHistogram", "summary"}
SPARSE = {"app.jank", "device.jitter"}


def identity(record):
    return record["kind"], record["scope"], record["name"]


def load(path):
    require(path, "missing --ledger: historical evidence is not self-certifying")
    ledger = json.loads(Path(path).read_text())
    require(ledger["target"] in ROUNDS, "invalid target")
    scenarios = ledger["scenarios"]
    require(set(scenarios) == (DEVICE if ledger["target"] == "device" else SIMULATOR),
            "ledger does not cover the registered scenarios")
    service = ledger["resource"]["service.name"]["stringValue"]
    require(isinstance(service, str) and service and ledger["resource"]["process.pid"],
            "expected service and process required")
    for scenario, spec in scenarios.items():
        require(set(spec["batches"]) == set(STREAMS), f"{scenario}: declare every exporter")
        kinds = set()
        sparse = set()
        for record in spec["signals"]:
            kind, scope, name = identity(record)
            require(scope and name and isinstance(record["attributes"], dict), "invalid signal identity or schema")
            require(type(record["count"]) is int and record["count"] > 0, "invalid record count")
            if record.get("sparse"):
                require(kind == "log" and name in SPARSE and record["count"] == 1, "invalid sparse signal")
                sparse.add(identity(record))
            if kind == "metric":
                metric = record["metric"]
                require(metric["kind"] in AGGREGATIONS and metric["point"], "missing metric point contract")
                if metric["kind"] in ("gauge", "sum"):
                    require(len({"asInt", "asDouble"}.intersection(metric["point"])) == 1, "invalid numeric point")
                else:
                    require("count" in metric["point"], "missing distribution count")
            kinds.add(kind)
        require(not any(identity(r) in sparse and not r.get("sparse") for r in spec["signals"]),
                "mixed sparse and required series")
        enabled = set()
        for stream, count in spec["batches"].items():
            require(type(count) is int and count >= 0, "invalid batch count")
            if count:
                enabled.add(STREAMS[stream][2])
        require(kinds == enabled and {"span", "log"} <= kinds, "inconsistent exporter contract")
        required = {"signpost"}
        if scenario in ("hang", "anr"):
            required.add("hang")
        if scenario == "network":
            required.add("http")
        if scenario == "crash":
            required.add("crash")
        if scenario in ("launch-cold", "launch-warm", "bgfg"):
            required.add("launch")
        if scenario == "bgfg":
            required.add("resume")
        require(required <= spec["detection"].keys() and all(type(n) is int and n > 0 for n in spec["detection"].values()),
                f"{scenario}: missing mandatory detection denominators")
    return ledger


def attributes(items):
    fields = {item["key"]: item["value"] for item in items}
    require(len(fields) == len(items), "duplicate OTLP attribute")
    return fields


def matches(actual, expected):
    if isinstance(expected, dict) and set(expected) == {"volatile"}:
        tag = expected["volatile"]
        if not isinstance(actual, dict) or set(actual) != {tag}:
            return False
        value = actual[tag]
        if tag == "intValue":
            return type(value) in (str, int) and str(value).removeprefix("-").isdigit()
        if tag == "doubleValue":
            return type(value) in (int, float) and math.isfinite(value)
        return type(value) is {"stringValue": str, "boolValue": bool, "bytesValue": str,
                               "arrayValue": dict, "kvlistValue": dict}.get(tag)
    if type(actual) is not type(expected):
        return False
    if isinstance(expected, dict):
        return actual.keys() == expected.keys() and all(matches(actual[k], v) for k, v in expected.items())
    if isinstance(expected, list):
        return len(actual) == len(expected) and all(matches(a, e) for a, e in zip(actual, expected))
    return actual == expected


def records(batch, stream):
    group, field, kind = STREAMS[stream]
    for resource in batch["resource" + group]:
        fields = attributes(resource["resource"]["attributes"])
        for scope in resource["scope" + group]:
            for item in scope[field]:
                attrs = attributes(item.get("attributes", []))
                name = item.get("name") if kind != "log" else (
                    item.get("eventName") or attrs.get("event.name", {}).get("stringValue"))
                record = {"kind": kind, "scope": scope["scope"]["name"], "name": name, "attributes": attrs}
                if kind != "metric":
                    for key in ("body", "severityNumber", "status", "kind"):
                        if key in item:
                            record["spanKind" if key == "kind" else key] = item[key]
                    yield fields, record
                    continue
                aggregation, = AGGREGATIONS.intersection(item)
                data = item[aggregation]
                require(data["dataPoints"], "metric has no data points")
                meta = {k: v for k, v in data.items() if k != "dataPoints"}
                for point in data["dataPoints"]:
                    require(int(point["timeUnixNano"]) > 0, "missing point timestamp")
                    attrs = attributes(point.get("attributes", []))
                    value = {k: v for k, v in point.items() if k not in ("attributes", "timeUnixNano", "startTimeUnixNano")}
                    metric = dict(kind=aggregation, unit=item.get("unit", ""), point=value, **meta)
                    yield fields, dict(record, attributes=attrs, metric=metric)


def read_batches(run, expected):
    accepted = collections.defaultdict(set)
    digests = {}
    payload = 0
    for request in run.server:
        if request["kind"] != "otlp":
            continue
        stream = request["path"].removeprefix("/v1/")
        require(request["path"] == "/v1/" + stream and stream in STREAMS, "unknown OTLP stream")
        require(type(request["bytes"]) is int and request["bytes"] > 0, "missing OTLP payload")
        index = request["batch"]
        require(type(index) is int and 0 <= index < expected[stream], f"{stream}: unexpected batch")
        digest = request["digest"]
        require(digest and digests.setdefault((stream, index), digest) == digest, f"{stream}: conflicting batch receipts")
        if run.info["record_started_ns"] <= request["received_ns"] < run.info["record_ended_ns"]:
            payload += request["bytes"]
        if 200 <= request["status"] < 300:
            require(index not in accepted[stream], "duplicate accepted batch")
            accepted[stream].add(index)
    observations = []
    for stream, count in expected.items():
        require(len(accepted[stream]) == count, f"{stream}: missing or unexpected server batches")
        path = Path(run.dir) / f"otlp-{stream}.jsonl"
        batches = path.read_text().splitlines() if path.exists() else []
        require(len(batches) == count, f"{stream}: collector batch count differs from ledger")
        for line in batches:
            items = list(records(json.loads(line), stream))
            require(items, f"{stream}: empty collector batch")
            observations.extend(items)
    return observations, payload


def describe(run, ledger, earlier):
    spec = ledger["scenarios"][run.info["scenario"]]
    items, payload = read_batches(run, spec["batches"])
    resource = ledger["resource"].copy()
    if resource["process.pid"] == {"intValue": "$pid"}:
        require(run.info["launched_pid"], "no measured pid")
        resource["process.pid"] = {"intValue": str(run.info["launched_pid"])}
    expected = collections.defaultdict(list)
    for pattern in spec["signals"]:
        expected[identity(pattern)].append(pattern)
    counts = collections.Counter()
    matched = collections.Counter()
    errors = set()
    for fields, record in items:
        pid = int(fields["process.pid"]["intValue"])
        if pid in earlier:
            continue
        key = identity(record)
        counts[key] += 1
        if key not in expected:
            errors.add("unexpected signal identity")
            continue
        if not matches(fields, resource) or (run.info.get("launched_pid") and pid != int(run.info["launched_pid"])
                                             and run.info["scenario"] != "crash"):
            errors.add(f"resource mismatch for {key}")
        variants = expected[key]
        hits = [i for i, pattern in enumerate(variants)
                if matches(record, {k: v for k, v in pattern.items() if k not in ("count", "sparse")})]
        if len(hits) != 1:
            errors.add(f"unmatched or ambiguous typed record for {key}")
        else:
            matched[key, hits[0]] += 1
    require(counts, "no measured OTLP records")
    count_errors = set()
    for key, variants in expected.items():
        if counts[key] == 0 and variants[0].get("sparse"):
            continue
        if counts[key] != sum(v["count"] for v in variants):
            count_errors.add(f"{key} count {counts[key]} differs from plan")
        elif any(matched[key, i] != v["count"] for i, v in enumerate(variants)):
            errors.add(f"wrong mix of {key} values")
    return {"records": counts, "schema_errors": errors, "count_errors": count_errors, "payload_bytes": payload}
