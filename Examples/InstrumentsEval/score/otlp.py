# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Reads the collector's OTLP JSON lines into flat span and log dicts."""

import json
import os


def _value(any_value):
    for key in ("stringValue", "boolValue", "doubleValue"):
        if key in any_value:
            return any_value[key]
    if "intValue" in any_value:
        return int(any_value["intValue"])
    if "arrayValue" in any_value:
        return [_value(v) for v in any_value["arrayValue"].get("values", [])]
    if "kvlistValue" in any_value:
        return {kv["key"]: _value(kv["value"]) for kv in any_value["kvlistValue"].get("values", [])}
    return None


def _attributes(items):
    return {item["key"]: _value(item.get("value", {})) for item in items or []}


def _lines(path):
    if not os.path.exists(path):
        return
    with open(path) as f:
        for line in f:
            line = line.strip()
            if line:
                yield json.loads(line)


def spans(run_dir):
    out = []
    for batch in _lines(os.path.join(run_dir, "otlp-traces.jsonl")):
        for resource_spans in batch.get("resourceSpans", []):
            resource = _attributes(resource_spans.get("resource", {}).get("attributes"))
            for scope_spans in resource_spans.get("scopeSpans", []):
                scope = scope_spans.get("scope", {}).get("name", "")
                for span in scope_spans.get("spans", []):
                    out.append({
                        "scope": scope, "name": span.get("name"), "trace_id": span.get("traceId"),
                        "span_id": span.get("spanId"), "parent_id": span.get("parentSpanId") or None,
                        "start_ns": int(span.get("startTimeUnixNano", 0)), "end_ns": int(span.get("endTimeUnixNano", 0)),
                        "attributes": _attributes(span.get("attributes")), "status": span.get("status", {}),
                        "events": [{"name": e.get("name"), "time_ns": int(e.get("timeUnixNano", 0)),
                                    "attributes": _attributes(e.get("attributes"))} for e in span.get("events", [])],
                        "resource": resource,
                    })
    return dedupe(out, lambda s: (s["trace_id"], s["span_id"]))


def logs(run_dir):
    out = []
    for batch in _lines(os.path.join(run_dir, "otlp-logs.jsonl")):
        for resource_logs in batch.get("resourceLogs", []):
            resource = _attributes(resource_logs.get("resource", {}).get("attributes"))
            for scope_logs in resource_logs.get("scopeLogs", []):
                scope = scope_logs.get("scope", {}).get("name", "")
                for record in scope_logs.get("logRecords", []):
                    attributes = _attributes(record.get("attributes"))
                    out.append({
                        "scope": scope, "event_name": record.get("eventName") or attributes.get("event.name"),
                        "time_ns": int(record.get("timeUnixNano") or 0),
                        "observed_ns": int(record.get("observedTimeUnixNano") or 0),
                        "attributes": attributes, "body": _value(record.get("body", {})) if record.get("body") else None,
                        "severity_number": record.get("severityNumber"),
                        "severity_text": record.get("severityText"),
                        "resource": resource,
                    })
    return dedupe(out, lambda r: (r["scope"], r["event_name"], r["time_ns"], json.dumps(r["attributes"], sort_keys=True, default=str)))


def dedupe(items, key):
    """A retried export the collector accepted twice would count twice."""
    seen = set()
    out = []
    for item in items:
        k = key(item)
        if k in seen:
            continue
        seen.add(k)
        out.append(item)
    return out
