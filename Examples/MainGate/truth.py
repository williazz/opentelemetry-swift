import itertools
import re
from collections import Counter
from statistics import median

import xctrace_tables
from plan import tables
from wire import require


def read(root, receipt, requests):
    scenario, pid = receipt["scenario"], receipt["pid"]
    require(type(pid) is int and pid > 0, "invalid launch PID")
    require(set(receipt["rows"]) == set(tables(scenario)), "table ledger")

    def table(name):
        rows = xctrace_tables.load(str(root / (name + ".xml.gz")))
        require(len(rows) == receipt["rows"][name], name + " row count")
        return rows

    def app(row):
        return f"({pid})" in (row.text("process") or "") or f"pid: {pid})" in (row.text("thread") or "")

    require(
        any(r.num("pid") == pid and r.text("process-name") == "MainGate" for r in table("process-info")),
        "process identity",
    )
    events = [r for r in table("os-signpost") if r.text("subsystem") == "io.opentelemetry.maingate" and app(r)]
    expected = ["start", "scene", "step1", "step2", "done"]
    if scenario == "hang":
        expected += ["block", "recover"]
    if scenario in ("nav", "tour"):
        expected += [f"Page{i}" for i in range(1, 5)]
    if scenario == "network":
        expected += [f"http{i}" for i in range(1, 5)]
    gate = [(r.text("message").strip(), r.num("time")) for r in events if r.text("name") == "gate"]
    install = any(k == "install-error" for k, _ in gate)
    require(Counter(k for k, _ in gate if k != "install-error") == Counter(expected), "signpost ledger")
    offsets = [
        int(re.sub(r"\D", "", r.text("message"))) - r.num("time") for r in events if r.text("name") == "sync"
    ]
    require(len(offsets) == len(gate) and max(offsets) - min(offsets) <= 2e6, "sync count or spread")
    offset = median(offsets)
    marks = dict(gate)
    start, end = marks["start"], marks["done"]
    seconds = (end - start) / 1e9
    require(start < marks["scene"] < marks["step1"] < marks["step2"] < end, "phase order")
    require((65 <= seconds <= 73) if scenario == "tour" else (10 <= seconds <= 19), "short or truncated run")

    def in_window(name):
        rows = table(name)
        require(all(r.text("process") and r.num("start") is not None for r in rows), name + " attribution")
        return [r for r in rows if app(r) and start <= r.num("start") < end]

    hangs = in_window("potential-hangs")
    if scenario == "hang":
        require(
            600e6 <= marks["recover"] - marks["block"] < 900e6
            and sum(
                r.num("start") <= marks["block"] + 50e6
                and r.num("start") + r.num("duration") >= marks["recover"] - 50e6
                for r in hangs
            )
            == 1,
            "no unique injected Hangs interval",
        )
    intervals = table("os-signpost-interval")
    span_names = Counter(
        r.text("start-message")
        for r in intervals
        if app(r) and r.text("subsystem") == "OpenTelemetry" and r.text("name") == "Span"
    )
    updates = sorted(
        {
            r.num("start")
            for r in intervals
            if r.text("name") == "UpdateSequence"
            and r.text("subsystem") == "com.apple.UIKit"
            and app(r)
            and start <= r.num("start") < end
        }
    )
    require(updates, "missing UIKit updates")
    observed = {
        "install": not install,
        "spans": span_names,
        "marks": {k: v + offset for k, v in gate},
        "seconds": seconds,
        "startup_s": (marks["scene"] - start) / 1e9,
    }
    if scenario != "tour":
        return observed
    ticks = [t for t in updates if marks["step1"] <= t < end]
    require(
        len(ticks) >= 45 * (end - marks["step1"]) / 1e9
        and ticks[0] - marks["step1"] < 1e9
        and end - ticks[-1] < 1e9,
        "truncated UIKit updates",
    )
    gaps = [b - a for a, b in itertools.pairwise(ticks)]
    period = median(gaps)
    require(15e6 <= period <= 18e6, "cadence not 60 Hz")
    samples = [r for r in table("time-profile") if app(r) and start <= r.num("time") < end]
    main = [r for r in samples if "Main Thread" in (r.text("thread") or "")]
    require(main and all(r.num("weight") and r.num("weight") > 0 for r in samples), "Time Profiler weights")
    require(max(r.num("time") for r in main) - min(r.num("time") for r in main) >= 55e9, "partial profile")
    footprint = [
        r.num("memory-physical-footprint")
        for r in table("sysmon-process")
        if app(r) and start <= r.num("time") < end
    ]
    require(len(footprint) >= 55 and all(x and x > 0 for x in footprint), "footprint coverage")
    cut = marks["scene"] + offset + 6e9
    steady = sum(r["bytes"] for r in requests if r["last_ns"] >= cut)
    if receipt["arm"] != "off":
        for family in ("logs", "traces"):
            times = [r["last_ns"] for r in requests if r["family"] == family]
            require(min(times) < cut <= max(times), f"missing {family} startup or steady batch")
    observed["cost"] = {
        "main_pp": 100 * sum(r.num("weight") for r in main) / (end - start),
        "cores": sum(r.num("weight") for r in samples) / (end - start),
        "MB": median(footprint) / 1e6,
        "KB_min": sum(r.get("bytes", 0) for r in requests) * 60 / seconds / 1000,
        "steady_KB_min": steady * 60e9 / (end + offset - cut) / 1000,
        "hangs": len(hangs),
        "hitches": len(in_window("hitches")),
        "gaps": sum(delta > 1.5 * period for delta in gaps),
    }
    return observed
