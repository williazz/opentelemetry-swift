#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Records one eval run on a Mac: the demo app plays one scenario on an iOS simulator while
xctrace records it, and the app's OTLP exports reach a local collector through a fault server.

Writes into --out: run.json, the xctrace trace's table of contents and exported tables
(tables/*.xml.gz), the collector's OTLP JSON (otlp-*.jsonl), the fault server's request log
(server.jsonl) and, for a crash run, Apple's crash report (crash.ips).

  mac/run.py --scenario hang --round 1 --seq 3 --seed 7 --udid <sim> --app <HackerNewsDemo.app> --out <dir>
"""

import argparse
import concurrent.futures
import gzip
import hashlib
import http.client
import http.server
import json
import os
import pwd
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import urllib.parse
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
EVAL_DIR = os.path.dirname(HERE)
BUNDLE_ID = "io.opentelemetry.HackerNewsDemo"
SERVER_PORT = 4400
COLLECTOR_PORT = 4318
# Same pin as Scripts/run-integration-tests.sh.
COLLECTOR_VERSION = "0.160.0"
COLLECTOR_SHA256_ARM64 = "a56143a40a2c205cdd63da4af0249f2534691785c14cdd2a0c532becb4335521"
# The tables the scorer reads. Everything else stays in the trace, which run.py keeps.
EXPORTED_SCHEMAS = {
    "potential-hangs", "hang-risks", "PointsOfInterestEvents", "OSSignpostIntervals",
    "coreanimation-commit-interval", "com-apple-cfnetwork-task-intervals",
    "com-apple-cfnetwork-transaction-intervals", "life-cycle-period", "ProcessCPUUsage", "time-profile",
    "process-info", "device-thermal-state-intervals", "os-log", "os-signpost",
}


def log(message):
    print("[run] %s" % message, file=sys.stderr, flush=True)


def wall_ns():
    return time.time_ns()


def ensure_pathwatch():
    binary = os.path.expanduser("~/eval/.pathwatch/pathwatch")
    source = os.path.join(HERE, "pathwatch.swift")
    if not os.path.exists(binary) or os.path.getmtime(binary) < os.path.getmtime(source):
        os.makedirs(os.path.dirname(binary), exist_ok=True)
        subprocess.run(["xcrun", "swiftc", "-O", source, "-o", binary], check=True)
    return binary


def default_gateway():
    result = subprocess.run(["route", "-n", "get", "default"], capture_output=True, text=True)
    match = re.search(r"gateway:\s*(\S+)", result.stdout)
    return match.group(1) if match else None


# The simulator shares the host's network, so taking the host's default route away is what an app
# sees as losing its connection, while localhost, which carries the OTLP exports, keeps working.
# A detached watchdog puts the route back after ROUTE_WATCHDOG_SECONDS even if this process dies.
ROUTE_WATCHDOG_SECONDS = 60


def route_down(gateway):
    subprocess.Popen(["sudo", "-n", "sh", "-c", "sleep %d; route -n get default >/dev/null 2>&1 || route -q add default %s"
                      % (ROUTE_WATCHDOG_SECONDS, gateway)],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    subprocess.run(["sudo", "-n", "route", "-q", "delete", "default"], capture_output=True)


def route_up(gateway):
    if default_gateway() is None:
        subprocess.run(["sudo", "-n", "route", "-q", "add", "default", gateway], capture_output=True)


def ensure_collector():
    directory = os.path.expanduser("~/eval/.collector/%s" % COLLECTOR_VERSION)
    binary = os.path.join(directory, "otelcol")
    if os.path.exists(binary):
        return binary
    os.makedirs(directory, exist_ok=True)
    asset = "otelcol_%s_darwin_arm64.tar.gz" % COLLECTOR_VERSION
    path = os.path.join(directory, asset)
    url = "https://github.com/open-telemetry/opentelemetry-collector-releases/releases/download/v%s/%s" % (COLLECTOR_VERSION, asset)
    subprocess.check_call(["curl", "-fsSL", "--retry", "3", "-o", path, url])
    with open(path, "rb") as f:
        if hashlib.sha256(f.read()).hexdigest() != COLLECTOR_SHA256_ARM64:
            sys.exit("collector checksum mismatch")
    subprocess.check_call(["tar", "-xzf", path, "-C", directory, "otelcol"])
    os.remove(path)
    return binary


class FaultServer(http.server.ThreadingHTTPServer):
    """Serves /eval/bytes for the network scenario and proxies OTLP to the collector, failing
    exports on the run's fault schedule."""

    daemon_threads = True

    def __init__(self, out, fault):
        super().__init__(("0.0.0.0", SERVER_PORT), FaultHandler)
        self.out = open(os.path.join(out, "server.jsonl"), "a")
        self.fault = fault
        self.lock = threading.Lock()
        self.attempts = {}
        self.batches = {}

    def record(self, entry):
        with self.lock:
            self.out.write(json.dumps(entry) + "\n")
            self.out.flush()

    def fault_for(self, path, digest):
        """retry: even-numbered batches per path fail twice with 503, odd ones once with 429 and
        Retry-After: 2."""
        with self.lock:
            attempt = self.attempts.get(digest, 0) + 1
            self.attempts[digest] = attempt
            if digest not in self.batches:
                self.batches[digest] = sum(1 for key in self.batches if key.startswith(path + ":"))
            batch = self.batches[digest]
        if self.fault != "retry":
            return attempt, batch, None
        if batch % 2 == 0 and attempt <= 2:
            return attempt, batch, (503, {})
        if batch % 2 == 1 and attempt <= 1:
            return attempt, batch, (429, {"Retry-After": "2"})
        return attempt, batch, None


class FaultHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        received = wall_ns()
        url = urllib.parse.urlparse(self.path)
        query = dict(urllib.parse.parse_qsl(url.query))
        if url.path != "/eval/bytes":
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        size = int(query.get("n", "0"))
        delay = int(query.get("delay_ms", "0")) / 1000
        status = int(query.get("status", "200"))
        time.sleep(delay)
        body = b"x" * size
        started = wall_ns()
        try:
            self.send_response(status)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(size))
            self.end_headers()
            self.wfile.write(body)
            ok = True
        except (BrokenPipeError, ConnectionResetError):
            ok = False
        self.server.record({"kind": "bytes", "i": query.get("i"), "n": size, "delay_ms": int(delay * 1000),
                            "status": status, "received_ns": received, "response_ns": started,
                            "sent_ns": wall_ns(), "delivered": ok})

    def do_POST(self):
        received = wall_ns()
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length)
        digest = self.path + ":" + hashlib.sha256(body).hexdigest()[:16]
        attempt, batch, fault = self.server.fault_for(self.path, digest)
        if fault:
            status, headers = fault
            self.send_response(status)
            for key, value in headers.items():
                self.send_header(key, value)
            self.send_header("Content-Length", "0")
            self.end_headers()
        else:
            connection = http.client.HTTPConnection("127.0.0.1", COLLECTOR_PORT, timeout=10)
            forwarded = {key: value for key, value in self.headers.items()
                         if key.lower() in ("content-type", "content-encoding")}
            try:
                connection.request("POST", self.path, body=body, headers=forwarded)
                response = connection.getresponse()
                status, payload = response.status, response.read()
            except OSError:
                status, payload = 502, b""
            self.send_response(status)
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        self.server.record({"kind": "otlp", "path": self.path, "bytes": length, "digest": digest,
                            "batch": batch, "attempt": attempt, "status": status,
                            "received_ns": received, "sent_ns": wall_ns()})


def simctl(*args, check=False, env=None):
    return subprocess.run(["xcrun", "simctl", *args], capture_output=True, text=True, check=check, env=env)


def app_environment(args, scenario):
    environment = {
        "INSTRUMENTS_EVAL": scenario["app_scenario"],
        "INSTRUMENTS_EVAL_ARM": scenario.get("arm", "on"),
        "INSTRUMENTS_EVAL_SEED": str(args.seed),
        "INSTRUMENTS_EVAL_SERVER": "http://localhost:%d" % SERVER_PORT,
        "OTEL_EXPORTER_OTLP_ENDPOINT": "http://localhost:%d" % SERVER_PORT,
    }
    if args.crash_type:
        environment["INSTRUMENTS_EVAL_CRASH"] = args.crash_type
    return environment


def prepare(args, scenario):
    simctl("terminate", args.udid, BUNDLE_ID)
    kind = scenario.get("prepare")
    if kind == "reinstall":
        simctl("uninstall", args.udid, BUNDLE_ID)
        simctl("install", args.udid, args.app, check=True)
    elif kind == "prime":
        env = dict(os.environ)
        env.update({"SIMCTL_CHILD_" + k: v for k, v in app_environment(args, {"app_scenario": "idle"}).items()})
        simctl("launch", args.udid, BUNDLE_ID, env=env)
        time.sleep(6)
        simctl("terminate", args.udid, BUNDLE_ID)
        time.sleep(1)


def drive(args, scenario, actions, started_ns, log_entries):
    for at, action in actions:
        delay = at - (wall_ns() - started_ns) / 1e9
        if delay > 0:
            time.sleep(delay)
        before = wall_ns()
        if action == "launch":
            env = dict(os.environ)
            env.update({"SIMCTL_CHILD_" + k: v for k, v in app_environment(args, scenario).items()})
            simctl("launch", args.udid, BUNDLE_ID, env=env)
        elif action == "background":
            simctl("launch", args.udid, "com.apple.Preferences")
        elif action == "foreground":
            simctl("launch", args.udid, BUNDLE_ID)
        elif action == "net-down":
            route_down(args.gateway)
        elif action == "net-up":
            route_up(args.gateway)
        elif action.startswith("net-flap:"):
            # net-flap:<period ms>:<toggles>, starting with down; an even count ends up.
            _, period_ms, toggles = action.split(":")
            for toggle in range(int(toggles)):
                at_ns = wall_ns()
                (route_down if toggle % 2 == 0 else route_up)(args.gateway)
                log_entries.append({"action": "net-down" if toggle % 2 == 0 else "net-up", "requested_ns": at_ns,
                                    "returned_ns": wall_ns(), "flap": True})
                time.sleep(max(0, int(period_ms) / 1000 - (wall_ns() - at_ns) / 1e9))
            route_up(args.gateway)
        log_entries.append({"action": action, "requested_ns": before, "returned_ns": wall_ns()})


def app_pid():
    result = subprocess.run(["pgrep", "-f", "HackerNewsDemo.app/HackerNewsDemo"], capture_output=True, text=True)
    pids = [int(p) for p in result.stdout.split()]
    return max(pids) if pids else None


def sample_footprint(out, stop):
    """xctrace exports no Allocations or VM Tracker table, so memory truth comes from Apple's
    `footprint`, which reads the same phys_footprint as Xcode's memory gauge."""
    with open(os.path.join(out, "footprint.jsonl"), "w") as f:
        while not stop.is_set():
            pid = app_pid()
            if pid:
                before = wall_ns()
                # footprint needs root to read another process's task port.
                result = subprocess.run(["sudo", "-n", "footprint", "-p", str(pid), "-f", "bytes", "--noCategories"],
                                        capture_output=True, text=True)
                match = re.search(r"phys_footprint:\s*(\d+)", result.stdout) or re.search(r"Footprint:\s*(\d+)\s*B", result.stdout)
                f.write(json.dumps({"pid": pid, "before_ns": before, "after_ns": wall_ns(),
                                    "bytes": int(match.group(1)) if match else None,
                                    "raw": None if match else result.stdout[-400:] + result.stderr[-200:]}) + "\n")
                f.flush()
            stop.wait(0.25)


def record(args, scenario, recipe, trace):
    command = ["xcrun", "xctrace", "record", "--no-prompt"]
    if recipe.get("template"):
        command += ["--template", recipe["template"]]
    for instrument in recipe.get("instruments", []):
        command += ["--instrument", instrument]
    command += ["--device", args.udid, "--time-limit", "%ds" % scenario["seconds"], "--output", trace]
    actions = list(scenario.get("drive", []))
    if recipe.get("all_processes"):
        # Apple's launch measurement begins in SpringBoard, so launch scenarios record every process
        # and the harness launches the app itself once the recording runs.
        command += ["--all-processes"]
        actions = [[recipe.get("launch_at", 3), "launch"]] + actions
    else:
        # xctrace drops --env for a simulator launch, so the settings go in as `-NAME value` launch
        # arguments, which the app reads from UserDefaults.
        command += ["--launch", "--", args.app]
        for key, value in app_environment(args, scenario).items():
            command += ["-" + key, value]
    log(" ".join(command))
    actions_log = []
    pathwatch = None
    if scenario.get("pathwatch"):
        pathwatch = subprocess.Popen([ensure_pathwatch()], stdout=open(os.path.join(args.out, "path.jsonl"), "w"),
                                     stderr=subprocess.DEVNULL)
    started = wall_ns()
    with open(os.path.join(args.out, "xctrace.log"), "w") as output:
        process = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT)
        driver = None
        sampler_stop = threading.Event()
        sampler = None
        if scenario.get("footprint"):
            sampler = threading.Thread(target=sample_footprint, args=(args.out, sampler_stop), daemon=True)
            sampler.start()
        if actions:
            driver = threading.Thread(target=drive, args=(args, scenario, actions, started, actions_log))
            driver.start()
        try:
            status = process.wait(timeout=scenario["seconds"] + 90)
        except subprocess.TimeoutExpired:
            log("xctrace did not stop; interrupting it")
            process.send_signal(signal.SIGINT)
            try:
                status = process.wait(timeout=60)
            except subprocess.TimeoutExpired:
                process.kill()
                status = "killed"
        if driver:
            driver.join()
        sampler_stop.set()
        if sampler:
            sampler.join(timeout=5)
        if pathwatch:
            pathwatch.terminate()
    return status, started, wall_ns(), actions_log


def export_tables(trace, out):
    toc_path = os.path.join(out, "toc.xml")
    with open(toc_path, "w") as f:
        subprocess.run(["xcrun", "xctrace", "export", "--input", trace, "--toc"], stdout=f, check=True, timeout=300)
    toc = ET.parse(toc_path).getroot()
    tables = os.path.join(out, "tables")
    os.makedirs(tables, exist_ok=True)
    jobs = []
    seen = {}
    for run in toc.findall("run"):
        number = run.get("number")
        for table in run.iter("table"):
            schema = table.get("schema")
            index = seen.get(schema, 0)
            seen[schema] = index + 1
            if schema not in EXPORTED_SCHEMAS:
                continue
            xpath = '/trace-toc/run[@number="%s"]/data/table[@schema="%s"]' % (number, schema)
            if index:
                xpath += "[%d]" % (index + 1)
            name = "%s%s.xml.gz" % (schema, "-%d" % index if index else "")
            jobs.append((schema, xpath, name, dict(table.attrib)))

    def export(job):
        schema, xpath, name, attributes = job
        result = subprocess.run(["xcrun", "xctrace", "export", "--input", trace, "--xpath", xpath],
                                capture_output=True, timeout=600)
        if result.returncode != 0:
            log("export of %s failed: %s" % (schema, result.stderr.decode()[-300:]))
            return None
        with gzip.open(os.path.join(tables, name), "wb") as f:
            f.write(result.stdout)
        return {"schema": schema, "file": name, "attributes": attributes, "rows": result.stdout.count(b"<row")}

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        return [entry for entry in pool.map(export, jobs) if entry]


def latest_crash_report(since_ns):
    # The computer's shell sets HOME to its workspace; crash reports go under the account's home.
    directory = os.path.join(pwd.getpwuid(os.getuid()).pw_dir, "Library/Logs/DiagnosticReports")
    candidates = []
    for name in os.listdir(directory) if os.path.isdir(directory) else []:
        path = os.path.join(directory, name)
        if name.startswith("HackerNewsDemo") and os.path.getmtime(path) * 1e9 >= since_ns:
            candidates.append(path)
    return max(candidates, key=os.path.getmtime) if candidates else None


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--scenario", required=True)
    parser.add_argument("--round", type=int, required=True)
    parser.add_argument("--seq", required=True)
    parser.add_argument("--seed", type=int, required=True)
    parser.add_argument("--udid", required=True)
    parser.add_argument("--app", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--crash-type")
    parser.add_argument("--measured", type=int, default=1)
    args = parser.parse_args()

    config = json.load(open(os.path.join(EVAL_DIR, "scenarios.json")))
    scenario = next(s for s in config["scenarios"] if s["id"] == args.scenario)
    recipe = config["recipes"][scenario["recipe"]]
    os.makedirs(args.out, exist_ok=True)
    args.gateway = default_gateway()
    if any(str(action).startswith("net-") for _, action in scenario.get("drive", [])) and not args.gateway:
        sys.exit("no default route to take away")

    # A collector or recording left behind by an interrupted run would take this run's data.
    subprocess.run(["pkill", "-f", "otelcol --config"], capture_output=True)
    subprocess.run(["pkill", "-f", "xctrace record"], capture_output=True)
    time.sleep(0.5)
    collector_env = dict(os.environ, EVAL_RUN_DIR=args.out)
    collector = subprocess.Popen([ensure_collector(), "--config", os.path.join(HERE, "collector.yaml")],
                                 env=collector_env, stdout=open(os.path.join(args.out, "collector.log"), "w"),
                                 stderr=subprocess.STDOUT)
    server = FaultServer(args.out, scenario.get("fault"))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        run(args, scenario, recipe, collector, server)
    finally:
        if args.gateway:
            route_up(args.gateway)
        if collector.poll() is None:
            collector.send_signal(signal.SIGTERM)
            try:
                collector.wait(timeout=20)
            except subprocess.TimeoutExpired:
                collector.kill()
        server.shutdown()
        server.server_close()


def collector_listening():
    try:
        connection = http.client.HTTPConnection("127.0.0.1", COLLECTOR_PORT, timeout=1)
        connection.request("GET", "/")
        connection.getresponse().read()
        return True
    except OSError:
        return False


def run(args, scenario, recipe, collector, server):
    for _ in range(40):
        if collector.poll() is not None:
            sys.exit("collector exited: see collector.log")
        if collector_listening():
            break
        time.sleep(0.25)
    else:
        sys.exit("collector never listened")

    prepare(args, scenario)
    trace = os.path.join(args.out, "run.trace")
    status, started, ended, actions = record(args, scenario, recipe, trace)
    if recipe.get("all_processes"):
        simctl("terminate", args.udid, BUNDLE_ID)

    after = scenario.get("after")
    after_window = None
    if after:
        env = dict(os.environ)
        env.update({"SIMCTL_CHILD_" + k: v for k, v in app_environment(args, {"app_scenario": after}).items()})
        after_started = wall_ns()
        simctl("launch", "--terminate-running-process", args.udid, BUNDLE_ID, env=env)
        time.sleep(12)
        simctl("terminate", args.udid, BUNDLE_ID)
        after_window = [after_started, wall_ns()]
        report = latest_crash_report(started)
        if report:
            shutil.copy(report, os.path.join(args.out, "crash.ips"))
    else:
        time.sleep(2)

    collector.send_signal(signal.SIGTERM)
    try:
        collector.wait(timeout=20)
    except subprocess.TimeoutExpired:
        collector.kill()

    export_error = None
    try:
        exported = export_tables(trace, args.out) if os.path.isdir(trace) else []
    except (subprocess.SubprocessError, ET.ParseError) as error:
        exported, export_error = [], str(error)[-300:]
    info = {
        "scenario": args.scenario, "app_scenario": scenario["app_scenario"], "arm": scenario.get("arm", "on"),
        "recipe": recipe, "round": args.round, "seq": args.seq, "seed": args.seed, "crash_type": args.crash_type,
        "udid": args.udid, "measured": args.measured, "xctrace_status": status,
        "record_started_ns": started, "record_ended_ns": ended, "after": after, "after_window_ns": after_window,
        "actions": actions, "tables": exported, "export_error": export_error,
        "host": subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True).stdout.strip(),
        "xcode": subprocess.run(["xcodebuild", "-version"], capture_output=True, text=True).stdout.split("\n")[0],
        "host_cpus": int(subprocess.run(["sysctl", "-n", "hw.ncpu"], capture_output=True, text=True).stdout.strip() or 0),
        "computer": os.environ.get("REVYL_COMPUTER_ID") or os.environ.get("EVAL_COMPUTER"),
        "app_sha256": hashlib.sha256(open(os.path.join(args.app, "HackerNewsDemo"), "rb").read()).hexdigest(),
    }
    with open(os.path.join(args.out, "run.json"), "w") as f:
        json.dump(info, f, indent=1)
    if os.environ.get("EVAL_DROP_TRACE"):
        shutil.rmtree(trace, ignore_errors=True)
    log("done %s status=%s tables=%d" % (args.scenario, status, len(exported)))


if __name__ == "__main__":
    main()
