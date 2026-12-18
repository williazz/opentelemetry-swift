# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""score.py <scenario> <run dir>...: scores each run run.sh wrote against its xctrace tables and prints one JSON
line per run, then a pooled summary with the thesis verdict. Scenarios: coredata, net, dyld."""
import json
import re
import statistics
import sys
from pathlib import Path


def load(run, name):
    path = Path(run) / name
    if not path.exists():
        return []
    if name.endswith(".jsonl"):
        return [json.loads(line) for line in path.read_text().splitlines() if line.strip()]
    return json.loads(path.read_text())


def raw(row, col):
    value = row.get(col)
    return None if value is None else value[0]


def fmt(row, col):
    value = row.get(col)
    return None if value is None else (value[1] or value[0])


def signposts(run):
    out = []
    for row in load(run, "os-signpost.json"):
        out.append({
            "t": int(raw(row, "time")),
            "name": fmt(row, "name"),
            "type": fmt(row, "event-type"),
            "message": fmt(row, "message"),
            "id": raw(row, "identifier") or raw(row, "signpost-id"),
        })
    return out


def clock_offset(marks):
    """Wall-clock nanoseconds minus trace nanoseconds, the median over the `sync` events."""
    offsets = [int(m["message"].replace(",", "")) - m["t"] for m in marks if m["name"] == "sync" and m["message"]]
    return statistics.median(offsets) if offsets else None


def truth_intervals(marks, offset):
    """The app's `truth` signpost intervals on the wall clock, with their labels."""
    begins, out = {}, []
    for m in sorted(marks, key=lambda m: m["t"]):
        if m["name"] != "truth":
            continue
        if m["type"] == "Begin":
            begins.setdefault(m["id"], []).append(m)
        elif m["type"] == "End" and begins.get(m["id"]):
            b = begins[m["id"]].pop()
            out.append({"start": b["t"] + offset, "end": m["t"] + offset, "label": b["message"] or ""})
    return out


def label_of(intervals, start, end):
    middle = (start + end) / 2
    for i in intervals:
        if i["start"] <= middle <= i["end"]:
            return i["label"]
    return None


def pct(values, q):
    if not values:
        return None
    values = sorted(values)
    k = (len(values) - 1) * q
    f = int(k)
    c = min(f + 1, len(values) - 1)
    return values[f] + (values[c] - values[f]) * (k - f)


def attr(span, key):
    return span["attributes"].get(key)


# Core Data ---------------------------------------------------------------------------------------------------------

SLACK_NS = 100_000


def score_coredata(run):
    marks = signposts(run)
    offset = clock_offset(marks)
    intervals = truth_intervals(marks, offset)
    spans = [s for s in load(run, "spans.jsonl") if s["scope"] == "io.opentelemetry.coredata"]
    save_truth = sorted(load(run, "core-data-save.json"), key=lambda r: int(raw(r, "start")))
    in_save = lambda r: (label_of(intervals, int(raw(r, "start")) + offset,
                                  int(raw(r, "start")) + offset + int(raw(r, "duration"))) or "").startswith("kind=save")
    all_fetches = load(run, "core-data-fetch.json")
    fetch_truth = sorted([r for r in all_fetches if not in_save(r)], key=lambda r: int(raw(r, "start")))
    fetch_spans = sorted([s for s in spans if attr(s, "db.operation.name") in ("fetch", "count")], key=lambda s: s["start_ns"])
    save_spans = sorted([s for s in spans if attr(s, "db.operation.name") == "save"], key=lambda s: s["start_ns"])

    fetch_pairs, used = [], set()
    for row in fetch_truth:
        start = int(raw(row, "start")) + offset
        best = None
        for i, s in enumerate(fetch_spans):
            if i in used or abs(s["start_ns"] - start) > 5_000_000:
                continue
            if best is None or abs(s["start_ns"] - start) < abs(fetch_spans[best]["start_ns"] - start):
                best = i
        if best is not None:
            used.add(best)
            fetch_pairs.append((row, fetch_spans[best]))
    rows_ok, start_err, dur_err = 0, [], []
    for row, s in fetch_pairs:
        count = int(raw(row, "fetch-count"))
        returned = attr(s, "db.response.returned_rows")
        if attr(s, "db.operation.name") == "count":
            rows_ok += count == 1
        else:
            rows_ok += returned is not None and int(returned) == count
        start_err.append((s["start_ns"] - (int(raw(row, "start")) + offset)) / 1e3)
        dur_err.append(((s["end_ns"] - s["start_ns"]) - int(raw(row, "duration"))) / 1e3)

    store_saves = [s for s in save_spans if attr(s, "ios.coredata.context.has_parent") != "true"]
    save_pairs, used = [], set()
    for row in save_truth:
        start = int(raw(row, "start")) + offset
        end = start + int(raw(row, "duration"))
        best = None
        for i, s in enumerate(store_saves):
            if i in used or not (s["start_ns"] <= start + SLACK_NS and s["end_ns"] >= end - SLACK_NS):
                continue
            if best is None or s["end_ns"] - s["start_ns"] < store_saves[best]["end_ns"] - store_saves[best]["start_ns"]:
                best = i
        if best is not None:
            used.add(best)
            save_pairs.append((row, store_saves[best]))
    counts_ok, counted = 0, 0
    for s in save_spans:
        label = label_of(intervals, s["start_ns"], s["end_ns"]) or ""
        want = {k: int(v) for k, v in re.findall(r"(inserts|updates|deletes)=(\d+)", label)}
        if not label.startswith("kind=save"):
            continue
        counted += 1
        got = {"inserts": int(attr(s, "ios.coredata.inserted_objects") or -1),
               "updates": int(attr(s, "ios.coredata.updated_objects") or -1),
               "deletes": int(attr(s, "ios.coredata.deleted_objects") or -1)}
        if all(got[k] == want.get(k, 0) for k in got) and ((attr(s, "ios.coredata.context.has_parent") == "true") == ("child=1" in label)):
            counts_ok += 1
    lead = [(int(raw(r, "start")) + offset - s["start_ns"]) / 1e3 for r, s in save_pairs]
    lag = [(s["end_ns"] - (int(raw(r, "start")) + offset + int(raw(r, "duration")))) / 1e3 for r, s in save_pairs]
    return {
        "run": str(run), "offset_ok": offset is not None,
        "fetch_truth": len(fetch_truth), "fetch_truth_in_save": len(all_fetches) - len(fetch_truth), "fetch_spans": len(fetch_spans), "fetch_matched": len(fetch_pairs),
        "fetch_rows_ok": rows_ok, "fetch_start_err_us": start_err, "fetch_dur_err_us": dur_err,
        "save_truth": len(save_truth), "store_save_spans": len(store_saves), "save_matched": len(save_pairs),
        "child_save_spans": len(save_spans) - len(store_saves), "save_counts_ok": counts_ok, "save_counted": counted,
        "save_lead_us": lead, "save_lag_us": lag,
    }


def summarize_coredata(runs):
    tot = lambda k: sum(r[k] for r in runs)
    pool = lambda k: [v for r in runs for v in r[k]]
    s = {
        "runs": len(runs),
        "fetch_recall": tot("fetch_matched") / max(tot("fetch_truth"), 1),
        "fetch_precision": tot("fetch_matched") / max(tot("fetch_spans"), 1),
        "fetch_rows_ok": tot("fetch_rows_ok") / max(tot("fetch_matched"), 1),
        "fetch_start_err_us_p50": pct([abs(v) for v in pool("fetch_start_err_us")], 0.5),
        "fetch_start_err_us_p95": pct([abs(v) for v in pool("fetch_start_err_us")], 0.95),
        "fetch_dur_err_us_p50": pct(pool("fetch_dur_err_us"), 0.5),
        "fetch_dur_err_us_p95": pct(pool("fetch_dur_err_us"), 0.95),
        "save_recall": tot("save_matched") / max(tot("save_truth"), 1),
        "save_precision": tot("save_matched") / max(tot("store_save_spans"), 1),
        "save_counts_ok": tot("save_counts_ok") / max(tot("save_counted"), 1),
        "child_saves_per_run": tot("child_save_spans") / max(len(runs), 1),
        "save_lag_us_p50": pct(pool("save_lag_us"), 0.5),
    }
    s["pass"] = bool(
        s["runs"] >= 10 and s["fetch_recall"] >= 0.98 and s["fetch_precision"] >= 0.98 and s["fetch_rows_ok"] == 1
        and s["fetch_start_err_us_p50"] is not None and s["fetch_start_err_us_p50"] <= 50
        and s["fetch_start_err_us_p95"] <= 500 and 0 <= s["fetch_dur_err_us_p50"] <= 100
        and s["save_recall"] >= 0.98 and s["save_precision"] >= 0.98 and s["save_counts_ok"] == 1
    )
    return s


# Network Connections -----------------------------------------------------------------------------------------------

def address(value):
    host, _, port = (value or "").rpartition(":")
    return host.strip("[]"), port


def score_net(run):
    spans = [s for s in load(run, "spans.jsonl") if s["name"].startswith("HTTP ")]
    stats = load(run, "NetworkConnectionStats.json")
    pids = {re.search(r"\((\d+)\)", fmt(r, "process") or "").group(1)
            for r in stats if "IOProbe" in (fmt(r, "process") or "") and re.search(r"\((\d+)\)", fmt(r, "process") or "")}
    for row in load(run, "process-info.json"):
        if "IOProbe" in json.dumps(row):
            pid = raw(row, "pid")
            if pid:
                pids.add(str(pid))
    truth = {}
    for row in load(run, "network-connection-detected.json"):
        pid = str(raw(row, "pid"))
        local_ip, local_port = address(fmt(row, "local-address"))
        remote_ip, remote_port = address(fmt(row, "remote-address"))
        if pid in pids and remote_port == "443":
            truth[local_port] = {"remote": remote_ip, "kind": fmt(row, "kind"), "serial": raw(row, "serial-number")}
    rx = {}
    for row in load(run, "network-connection-update.json"):
        serial = raw(row, "connection-serial")
        rx[serial] = rx.get(serial, 0) + int(raw(row, "rx-bytes") or 0)
    network = [s for s in spans if attr(s, "network.local.port")]
    opened = [s for s in network if attr(s, "ios.network.connection.reused") == "false"]
    reused = [s for s in network if attr(s, "ios.network.connection.reused") == "true"]
    matched = [p for p, t in truth.items()
               if any(attr(s, "network.local.port") == p and attr(s, "network.peer.address") == t["remote"] for s in opened)]
    bytes_ratio = []
    for p, t in truth.items():
        sdk = sum(int(attr(s, "http.response.size") or 0) for s in network if attr(s, "network.local.port") == p)
        if sdk and rx.get(t["serial"]):
            bytes_ratio.append(rx[t["serial"]] / sdk)
    return {
        "run": str(run), "pids": sorted(pids), "spans": len(spans), "spans_with_connection": len(network),
        "truth_connections": len(truth), "truth_matched": len(matched), "opened_spans": len(opened),
        "opened_in_truth": sum(1 for s in opened if attr(s, "network.local.port") in truth),
        "reused_spans": len(reused), "reused_in_truth": sum(1 for s in reused if attr(s, "network.local.port") in truth),
        "bytes_ratio": bytes_ratio,
    }


def summarize_net(runs):
    tot = lambda k: sum(r[k] for r in runs)
    s = {
        "runs": len(runs),
        "connection_recall": tot("truth_matched") / max(tot("truth_connections"), 1),
        "connection_precision": tot("opened_in_truth") / max(tot("opened_spans"), 1),
        "reuse_consistency": tot("reused_in_truth") / max(tot("reused_spans"), 1),
        "coverage": tot("spans_with_connection") / max(tot("spans"), 1),
        "truth_bytes_over_sdk_bytes_p50": pct([v for r in runs for v in r["bytes_ratio"]], 0.5),
    }
    s["pass"] = bool(s["runs"] >= 10 and s["connection_recall"] >= 0.95 and s["connection_precision"] >= 0.95
                     and s["reuse_consistency"] >= 0.99 and s["coverage"] >= 0.99)
    return s


# dyld Activity -----------------------------------------------------------------------------------------------------

def unsigned_integer(value):
    return int(value) if str(value).isdecimal() else None


def score_dyld(run):
    rows = load(run, "dyld-activity-interval.json")
    launches = [r for r in rows if fmt(r, "type") == "Launch Executable" and fmt(r, "level") == "2"]
    launch = launches[0] if len(launches) == 1 else {}
    start = unsigned_integer(raw(launch, "start"))
    duration = unsigned_integer(raw(launch, "duration"))
    valid = start is not None and duration is not None and duration > 0
    paths = set()
    for r in rows:
        path = fmt(r, "path") or ""
        if fmt(r, "type") == "Map Image" and "/IOProbe.app/" in path:
            mapped = unsigned_integer(raw(r, "start"))
            if mapped is None:
                valid = False
            elif valid and start <= mapped < start + duration:
                paths.add(path)
    spans = load(run, "spans.jsonl")
    starts = [s for s in spans if s["name"] == "app.start"]
    value = starts[0].get("attributes", {}).get("app.start.dyld.embedded_images") if len(starts) == 1 else None
    return {"run": str(run), "truth_map_images": len(paths) if valid else None,
            "valid": valid and bool(paths) and bool(spans),
            "paths": sorted(p.split("/IOProbe.app/")[1] for p in paths),
            "app_start_spans": len(starts), "embedded_images": unsigned_integer(value)}


def summarize_dyld(runs):
    exact = sum(1 for r in runs if r["app_start_spans"] == 1 and (r["truth_map_images"] or 0) > 0
                and r["embedded_images"] == r["truth_map_images"])
    s = {"runs": len(runs), "exact": exact, "exact_share": exact / max(len(runs), 1)}
    distinct = {Path(r["run"]).resolve() for r in runs if r.get("run")}
    valid = len(runs) == len(distinct) >= 10 and all(r["valid"] for r in runs)
    s["pass"] = valid and exact == len(runs)
    s["verdict"] = "invalid" if not valid else "pass" if s["pass"] else "fail"
    return s


if __name__ == "__main__":
    scenario, runs = sys.argv[1], sys.argv[2:]
    scorer = {"coredata": score_coredata, "net": score_net, "dyld": score_dyld}[scenario]
    summary = {"coredata": summarize_coredata, "net": summarize_net, "dyld": summarize_dyld}[scenario]
    results = []
    for run in runs:
        result = scorer(run)
        results.append(result)
        print(json.dumps({k: v for k, v in result.items() if not isinstance(v, list) or len(v) < 8}))
    print(json.dumps({"summary": summary(results)}, indent=1))
