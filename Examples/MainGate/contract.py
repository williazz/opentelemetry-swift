import math
from collections import Counter, defaultdict
from urllib.parse import urlsplit

from wire import require

OTEL = "io.opentelemetry."
GATE = OTEL + "maingate"
LIFE = OTEL + "lifecycle"
VITALS = OTEL + "vitals"
HANG = OTEL + "apphang"
REPLAY = OTEL + "sessionreplay"
MEMORY = [
    "process.memory." + suffix
    for suffix in ("usage", "resident", "virtual", "compressed", "heap.usage", "heap.allocations")
]
PHASES = ["app.start." + suffix for suffix in ("pre_init", "app_init", "scene_setup", "render")]
REQUIRED_RESOURCE = {
    "service.name": "MainGate",
    "service.version": "1.0 (1)",
    "telemetry.sdk.name": "opentelemetry",
    "telemetry.sdk.language": "swift",
    "telemetry.sdk.version": "3.0.0",
    "os.type": "darwin",
    "os.name": "iOS",
}
SPARSE = {
    ("log", HANG, "device.profile"),
    ("log", HANG, "app.jank"),
    ("log", HANG, "device.jitter"),
    ("log", OTEL + "sessions", "session.end"),
    ("log", VITALS, "device.memory.pressure"),
    ("log", OTEL + "network-status", "network.change"),
}


def check(records, scenario, pid, truth):
    require(records, "no records")
    results = {}
    seen = defaultdict(list)

    def rule(number, signal, ok):
        key = f"R{number} {signal}"
        results[key] = bool(ok) and results.get(key, True)

    for record in records:
        seen[record[:3]].append(record)
    expected = {
        ("span", GATE, "gate.step"): 2,
        ("log", GATE, "gate.event"): 2,
        ("metric", GATE, "gate.steps"): 1,
        ("metric", LIFE, "app.start.duration"): 1,
        ("span", LIFE, "app.start"): 1,
        ("log", OTEL + "sessions", "session.start"): 1,
        ("metric", VITALS, "process.paging.faults"): 2,
        ("log", REPLAY, "session.replay.snapshot"): None,
        ("log", VITALS, "device.power"): None,
        ("log", VITALS, "device.thermal"): None,
        **{("span", LIFE, name): 1 for name in PHASES},
        **{("metric", VITALS, name): 1 for name in MEMORY},
    }
    if scenario in ("nav", "tour"):
        expected["log", OTEL + "screen", "app.navigation.complete"] = 4
    if scenario == "tour":
        expected["log", HANG, "device.runloop"] = 1
        expected["log", VITALS, "device.activity"] = 1
        expected["log", REPLAY, "session.replay.mutation"] = None
    if scenario == "network":
        expected["span", "NSURLSession", "HTTP GET"] = 4
    if scenario == "hang":
        expected["span", HANG, "device.hang"] = 1
    for key, count in expected.items():
        signal = "/".join(key)
        rule(1, signal, key in seen)
        if count is not None:
            rule(3, signal, len(seen.get(key, [])) == count)

    session = seen.get(("log", OTEL + "sessions", "session.start"), [])
    sid = session[0][4].get("session.id") if session else None
    launches = seen.get(("span", LIFE, "app.start"), [])
    launch = launches[0] if launches else None
    marks = truth["marks"]
    rule(4, "provider and instrumentation install", truth["install"])
    groups = defaultdict(list)
    sparse = Counter()
    for key, group in seen.items():
        if key not in expected and key != ("log", REPLAY, "session.replay.mutation"):
            if key not in SPARSE:
                rule(1, "/".join(key), False)
            sparse["/".join(key)] = len(group)
    for family, scope, name, resource, a, value, end in records:
        signal = f"{family}/{scope}/{name}"
        valid = all(resource.get(k) == ("string_value", v) for k, v in REQUIRED_RESOURCE.items())
        valid &= resource.get("process.pid") == ("int_value", pid) and resource == records[0][3]
        valid &= all(
            resource.get(k, (None,))[0] == "string_value" and resource[k][1]
            for k in ("os.version", "device.model.identifier", "app.installation.id")
        )
        rule(2, signal + " resource", valid)

        def attr(key, kind, test=lambda x: True, a=a, signal=signal):
            pair = a.get(key)
            rule(2, f"{signal} {key}", pair is not None and pair[0] == kind and test(pair[1]))

        def exact(key, kind, want):
            attr(key, kind, lambda x: x == want)

        if family != "metric" and name != "session.end":
            attr("session.id", "string_value", lambda x: bool(x) and ("string_value", x) == sid)
        if name == "session.start":
            exact("session.sampling_decision", "string_value", "sampled")
        if family == "span":
            rule(2, signal + " interval", 0 < value <= end)
        if family == "metric":
            if scenario == "tour":
                rule(4, signal + " 60s", 58 <= (end[1] - marks["start"]) / 1e9 <= 66)
            if name != "app.start.duration":
                rule(2, signal + " point", end[0] == "sum" and value[0] == "as_int" and value[1] >= 0)
        if name in ("gate.step", "gate.event"):
            attr("gate.step", "int_value", lambda x: x in (1, 2))
            step = a.get("gate.step", (None, None))[1]
            groups[name].append(step)
            exact("gate.scenario", "string_value", scenario)
            exact("gate.ready", "bool_value", True)
            exact("gate.ratio", "double_value", 0.25)
            exact("thread.is_main", "bool_value", True)
            attr("thread.id", "int_value", lambda x: x > 0)
            attr("user.hash", "string_value", bool)
            attr("network.connection.type", "string_value", bool)
            attr("process.memory.usage", "int_value", lambda x: x > 0)
            for key in ("used_time", "available_time", "utilization"):
                attr("process.cpu." + key, "double_value", lambda x: math.isfinite(x) and x >= 0)
            if scenario in ("nav", "tour") and step == 2:
                exact("app.screen.name", "string_value", "Page4")
            if name == "gate.event":
                rule(2, signal + " body", value == ("string_value", "ready"))
            stamp = end if family == "log" else value
            rule(
                4,
                signal + " mark",
                type(step) is int and step in (1, 2) and abs(stamp - marks[f"step{step}"]) < 250e6,
            )
        elif name == "gate.steps":
            rule(2, signal, a == {"gate.scenario": ("string_value", scenario)} and value == ("as_int", 3))
        elif name in MEMORY:
            rule(2, signal, not a and (name.endswith("compressed") or value[1] > 0))
        elif name == "process.paging.faults":
            attr("system.paging.fault.type", "string_value", lambda x: x in ("major", "minor"))
            groups[name].append(a.get("system.paging.fault.type", (None, None))[1])
            rule(2, signal, len(a) == 1)
        elif name == "app.start":
            exact("app.start.outcome", "string_value", "completed")
            attr("app.start.type", "string_value", lambda x: x in ("cold", "warm", "prewarmed"))
            attr("app.start.dyld.embedded_images", "int_value", lambda x: x >= 0)
            rule(4, signal, value <= marks["start"] < end <= marks["step1"])
        elif name == "app.start.duration":
            ok = launch and a == {"app.start.type": launch[4].get("app.start.type")} and value[0] == "histogram"
            rule(
                2,
                signal,
                ok
                and value[1].count == sum(value[1].bucket_counts) == 1
                and abs(value[1].sum - (launch[6] - launch[5]) / 1e9) < 0.00001,
            )
        elif name == "app.navigation.complete":
            attr("app.navigation.sequence", "int_value", lambda x: x in range(1, 5))
            seq = a.get("app.navigation.sequence", (None, None))[1]
            page = f"Page{seq}"
            groups[name].append(seq)
            exact("app.screen.name", "string_value", page)
            exact("app.navigation.destination.name", "string_value", page)
            exact("app.screen.type", "string_value", "manual")
            rule(4, signal, page in marks and abs(end - marks[page]) < 250e6)
        elif name == "HTTP GET":
            exact("http.method", "string_value", "GET")
            exact("http.status_code", "int_value", 200)
            exact("http.response.body.size", "int_value", 256)
            attr("http.url", "string_value", bool)
            url = a.get("http.url", (None, ""))[1]
            groups[name].append(urlsplit(url).path.split("/")[-1] if isinstance(url, str) else None)
        elif name == "device.hang":
            rule(
                4,
                signal,
                scenario == "hang"
                and abs(value - marks["block"]) < 100e6
                and abs(end - marks["recover"]) < 100e6,
            )
        elif name == "device.activity":
            attr(name + ".period", "double_value", lambda x: 55 <= x <= 66)
            attr(name + ".thread_count", "int_value", lambda x: x > 0)
            attr(name + ".threads", "string_value", bool)
            for counter in ("syscall", "mach_trap", "context_switch", "fault"):
                attr(f"{name}.{counter}_count", "int_value", lambda x: x >= 0)
            attr(name + ".system_cpu_utilization", "double_value", lambda x: 0 <= x <= 1)
        elif name == "device.runloop":
            attr(name + ".period", "double_value", lambda x: 55 <= x <= 66)
            attr(name + ".pass_count", "int_value", lambda x: x > 0)
            attr(name + ".busy_time", "double_value", lambda x: 0 <= x <= 66)
        elif name == "device.power":
            attr(name + ".low_power_mode", "bool_value")
        elif name == "device.thermal":
            attr(name + ".state", "string_value", lambda x: x in ("nominal", "fair", "serious", "critical"))
        elif scope == REPLAY:
            exact("session.replay.version", "int_value", 1)
            exact("session.replay.format", "string_value", "wireframe")
            attr("session.replay.sequence", "int_value")
            groups["replay"].append(a.get("session.replay.sequence", (None, None))[1])
            rule(
                2,
                signal + " body",
                value and value[0] == "string_value" and value[1] and "MainGate" not in value[1],
            )
    require(Counter(groups["replay"]) == Counter(range(len(groups["replay"]))), "replay gap or duplicate")
    rule(3, "gate.step", Counter(groups["gate.step"]) == Counter([1, 2]))
    rule(3, "gate.event", Counter(groups["gate.event"]) == Counter([1, 2]))
    rule(3, "process.paging.faults", Counter(groups["process.paging.faults"]) == Counter(["minor", "major"]))
    if scenario == "network":
        rule(4, "HTTP GET", Counter(groups["HTTP GET"]) == Counter("1234"))
    if scenario in ("nav", "tour"):
        rule(4, "app.navigation.complete", Counter(groups["app.navigation.complete"]) == Counter(range(1, 5)))
    return results, sparse
