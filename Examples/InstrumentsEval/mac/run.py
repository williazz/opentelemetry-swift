#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Records one eval run on a Mac: the demo app plays one scenario on an iOS simulator or, with
--device, on a USB-connected iPhone while xctrace records it, and the app's OTLP exports reach a
local collector through a fault server.

Writes into --out: run.json, the xctrace trace's table of contents and exported tables
(tables/*.xml.gz), the collector's OTLP JSON (otlp-*.jsonl), the fault server's request log
(server.jsonl) and, for a crash run, Apple's crash report (crash.ips).

  mac/run.py --scenario hang --round 1 --seq 3 --seed 7 --udid <sim> --app <HackerNewsDemo.app> --out <dir>
  mac/run.py --device --host <Mac IP the phone reaches> --bundle-id <id> --scenario hang ... --udid <iPhone>
"""

import argparse
import concurrent.futures
import datetime
import glob
import gzip
import hashlib
import http.client
import http.server
import json
import os
import pwd
import re
import resource
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
EVAL_DIR = os.path.dirname(HERE)
BUNDLE_ID = "io.opentelemetry.HackerNewsDemo"
EVAL_HOME = os.path.expanduser(os.environ.get("EVAL_HOME", "~/eval"))
# EVAL_SERVER_PORT moves the fault server off 4400, so a second phone can run beside the first.
SERVER_PORT = int(os.environ.get("EVAL_SERVER_PORT", "4400"))
DEVICE_PAGE_SIZE = 16384
# Logical cores by product type, for when devicectl doesn't report them.
DEVICE_CORES = {"iPhone17,2": 6, "iPhone18,3": 6}
# EVAL_COLLECTOR_PORT moves the collector off 4318 when something else on the Mac listens there.
COLLECTOR_PORT = int(os.environ.get("EVAL_COLLECTOR_PORT", "4318"))
# Same pin as Scripts/run-integration-tests.sh.
COLLECTOR_VERSION = "0.160.0"
COLLECTOR_SHA256_ARM64 = "a56143a40a2c205cdd63da4af0249f2534691785c14cdd2a0c532becb4335521"
# The tables the scorer reads. Everything else stays in the trace, which run.py keeps.
EXPORTED_SCHEMAS = {
    "potential-hangs", "hang-risks", "PointsOfInterestEvents", "OSSignpostIntervals", "os-signpost-interval",
    "coreanimation-commit-interval", "com-apple-cfnetwork-task-intervals",
    "com-apple-cfnetwork-transaction-intervals", "life-cycle-period", "ProcessCPUUsage", "time-profile",
    "process-info", "device-thermal-state-intervals", "os-log", "os-signpost",
    # Device-only instruments: Activity Monitor, Hitches, Core Animation FPS, Network Connections,
    # HTTP Traffic (task intervals, above), Power Profiler and Virtual Memory Trace.
    "sysmon-process", "hitches", "hitches-updates", "core-animation-fps-estimate", "NetworkConnectionStats",
    "network-connection-detected", "ProcessSubsystemPowerImpact", "SystemPowerLevel", "virtual-memory",
}


def log(message):
    print("[run] %s" % message, file=sys.stderr, flush=True)


def wall_ns():
    return time.time_ns()


def ensure_tool(name):
    binary = os.path.expanduser("~/eval/.tools/%s" % name)
    source = os.path.join(HERE, "%s.swift" % name)
    if not os.path.exists(binary) or os.path.getmtime(binary) < os.path.getmtime(source):
        os.makedirs(os.path.dirname(binary), exist_ok=True)
        subprocess.run(["xcrun", "swiftc", "-O", source, "-o", binary], check=True)
    return binary


# The simulator shares the host's network, so the host losing its primary IPv4 service is what an
# app sees as losing its connection, while localhost, which carries the OTLP exports and the
# scenario's requests, keeps working. A detached watchdog restores the service after
# NETWORK_WATCHDOG_SECONDS even if this process dies.
NETWORK_WATCHDOG_SECONDS = 60


def network_down():
    netstate = ensure_tool("netstate")
    subprocess.Popen(["sudo", "-n", "sh", "-c", "sleep %d; %s up" % (NETWORK_WATCHDOG_SECONDS, netstate)],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    subprocess.run(["sudo", "-n", netstate, "down"], capture_output=True)


def network_up():
    subprocess.run(["sudo", "-n", ensure_tool("netstate"), "up"], capture_output=True)


def ensure_collector():
    directory = os.path.join(EVAL_HOME, ".collector", COLLECTOR_VERSION)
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


def devicectl(*args, timeout=120):
    """Runs one devicectl command and returns (returncode, its JSON result or None, output)."""
    with tempfile.NamedTemporaryFile(suffix=".json") as f:
        try:
            result = subprocess.run(["xcrun", "devicectl", *args, "--timeout", str(timeout), "-j", f.name],
                                    capture_output=True, text=True, timeout=timeout + 30)
        except subprocess.TimeoutExpired:
            return None, None, "timed out"
        try:
            data = json.load(open(f.name)).get("result")
        except (OSError, ValueError):
            data = None
    return result.returncode, data, (result.stdout + result.stderr)[-600:]


def app_environment(args, scenario):
    server = "http://%s:%d" % (args.host, SERVER_PORT)
    environment = {
        "INSTRUMENTS_EVAL": scenario["app_scenario"],
        "INSTRUMENTS_EVAL_ARM": scenario.get("arm", "on"),
        "INSTRUMENTS_EVAL_SEED": str(args.seed),
        "INSTRUMENTS_EVAL_SERVER": server,
        "OTEL_EXPORTER_OTLP_ENDPOINT": server,
    }
    if args.crash_type:
        environment["INSTRUMENTS_EVAL_CRASH"] = args.crash_type
    if os.environ.get("EVAL_SIGNPOST"):
        environment["INSTRUMENTS_EVAL_SIGNPOST"] = os.environ["EVAL_SIGNPOST"]
    # The agent arms read the arm through the Info.plist configuration's substitutions.
    if os.environ.get("EVAL_AGENT_ARM"):
        environment["OTEL_AGENT_ARM"] = os.environ["EVAL_AGENT_ARM"]
    arm = scenario.get("arm", "on")
    environment["EVAL_REPLAY"] = "true" if arm == "on" else "false"
    environment["EVAL_OTEL_DISABLED"] = "true" if arm == "off" else "false"
    return environment


def launch_arguments(environment):
    """xctrace and devicectl drop or cannot set the environment, so settings go in as `-NAME value`
    launch arguments, which the app reads from UserDefaults."""
    out = []
    for key, value in environment.items():
        out += ["-" + key, value]
    return out


class Simulator:
    samples_footprint = True

    def __init__(self, args):
        self.args = args

    def launch(self, environment=None, terminate_existing=False):
        env = dict(os.environ)
        env.update({"SIMCTL_CHILD_" + k: v for k, v in (environment or {}).items()})
        simctl("launch", *(["--terminate-running-process"] if terminate_existing else []), self.args.udid,
               self.args.bundle_id, env=env)

    def terminate(self):
        simctl("terminate", self.args.udid, self.args.bundle_id)

    def reinstall(self):
        simctl("uninstall", self.args.udid, self.args.bundle_id)
        simctl("install", self.args.udid, self.args.app, check=True)

    def install_over(self):
        simctl("install", self.args.udid, self.args.app, check=True)

    def purge_page_cache(self):
        subprocess.run(["sync"], check=True)
        subprocess.run(["sudo", "-n", "purge"], check=True)

    def background(self):
        simctl("launch", self.args.udid, "com.apple.Preferences")

    def reset_instruments(self):
        """Xcode 27.2's host DTServiceHub can fail to start kernel tracing for the next recording,
        and crashes in `authorized_ktrace_start_fd`; xctrace then never stops. Each recording gets
        a fresh hub, which xctrace launches on demand, and reset kernel tracing."""
        subprocess.run(["pkill", "-f", "SharedFrameworks/DVTInstrumentsFoundation.framework/Resources/DTServiceHub"])
        # A hub that exits mid-recording leaves kernel tracing configured with no owner, which the
        # next hub's ktrace start trips on.
        subprocess.run(["sudo", "-n", "ktrace", "reset"])
        time.sleep(1)

    def foreground(self):
        simctl("launch", self.args.udid, self.args.bundle_id)

    def xctrace_target(self):
        # xctrace launches a simulator app properly only from a bundle named after its executable:
        # from `manual.app` it starts a process that never runs the scenario.
        name = os.path.splitext(os.path.basename(os.path.normpath(self.args.app)))[0]
        if name != "HackerNewsDemo":
            sys.exit("--app must be a bundle named HackerNewsDemo.app, not %s" % os.path.basename(self.args.app))
        return self.args.app

    def copy_crash_report(self, since_ns, destination):
        report = latest_crash_report(since_ns)
        if report:
            shutil.copy(report, destination)
        return report

    def describe(self):
        return {"target": "simulator", "target_cpus": os.cpu_count()}


class Device:
    """A USB-connected iPhone driven through devicectl. Memory truth comes from xctrace's Activity
    Monitor (sysmon-process) instead of `footprint`, which cannot read a device process."""

    samples_footprint = False

    def __init__(self, args):
        self.args = args

    def launch(self, environment=None, terminate_existing=False):
        code, _, output = devicectl("device", "process", "launch", "--device", self.args.udid,
                                    *(["--terminate-existing"] if terminate_existing else []),
                                    self.args.bundle_id, *launch_arguments(environment or {}))
        if code != 0:
            log("launch failed: %s" % output)

    def pids(self):
        _, apps, _ = devicectl("device", "info", "apps", "--device", self.args.udid, "--bundle-id", self.args.bundle_id)
        _, processes, _ = devicectl("device", "info", "processes", "--device", self.args.udid)
        if not processes:
            return []
        # devicectl from Xcode 26 lists no apps on an iOS 27 phone, so fall back to the bundle's name.
        bundle = "/%s/" % os.path.basename(os.path.normpath(self.args.app))
        url = apps["apps"][0]["url"] if apps and apps.get("apps") else None
        return [p["processIdentifier"] for p in processes.get("runningProcesses", [])
                if (p.get("executable", "").startswith(url) if url else bundle in p.get("executable", ""))]

    def terminate(self):
        for pid in self.pids():
            devicectl("device", "process", "terminate", "--device", self.args.udid, "--pid", str(pid))

    def reinstall(self):
        """Installs over the app instead of uninstalling it first: an uninstall drops the Local Network
        permission, and the prompt it brings back blocks every export until someone taps Allow. The
        reinstalled binary still starts with nothing in the page cache."""
        code, _, output = devicectl("device", "install", "app", "--device", self.args.udid, self.args.app, timeout=300)
        if code != 0:
            sys.exit("install failed: %s" % output)

    def background(self):
        devicectl("device", "process", "launch", "--device", self.args.udid, "com.apple.Preferences")

    def foreground(self):
        devicectl("device", "process", "launch", "--device", self.args.udid, self.args.bundle_id)

    def xctrace_target(self):
        return self.args.bundle_id

    def copy_crash_report(self, since_ns, destination):
        """The newest HackerNewsDemo .ips the phone wrote since the recording began, for this bundle."""
        for _ in range(10):
            _, listing, _ = devicectl("device", "info", "files", "--device", self.args.udid,
                                      "--domain-type", "systemCrashLogs")
            candidates = []
            for entry in (listing or {}).get("files", []):
                name = entry.get("relativePath") or ""
                if not (os.path.basename(name).startswith("HackerNewsDemo") and name.endswith(".ips")):
                    continue
                modified = entry.get("metadata", {}).get("lastModDate")
                when = datetime.datetime.strptime(modified, "%Y-%m-%dT%H:%M:%S.%fZ").replace(
                    tzinfo=datetime.timezone.utc).timestamp() * 1e9 if modified else 0
                if when >= since_ns - 5e9:
                    candidates.append((when, name))
            for _, name in sorted(candidates, reverse=True):
                with tempfile.TemporaryDirectory() as directory:
                    local = os.path.join(directory, os.path.basename(name))
                    devicectl("device", "copy", "from", "--device", self.args.udid, "--domain-type", "systemCrashLogs",
                              "--source", name, "--destination", local)
                    try:
                        header = json.loads(open(local).readline())
                    except (OSError, ValueError):
                        continue
                    if header.get("bundleID") == self.args.bundle_id:
                        shutil.copy(local, destination)
                        return name
            time.sleep(2)
        return None

    def describe(self):
        _, details, _ = devicectl("device", "info", "details", "--device", self.args.udid)
        hardware = (details or {}).get("hardwareProperties", {})
        device = (details or {}).get("deviceProperties", {})
        cpus = (details or {}).get("properties", {}).get("hardware", {}).get("cpuCount", {}).get("logicalCores")
        # devicectl from Xcode 26 reports no core count; fall back to the model's.
        cpus = cpus or DEVICE_CORES.get(hardware.get("productType"))
        return {"target": "device", "udid_sha256": hashlib.sha256(self.args.udid.encode()).hexdigest(),
                "device_model": hardware.get("marketingName"), "device_product_type": hardware.get("productType"),
                "device_os_version": device.get("osVersionNumber"), "device_os_build": device.get("osBuildUpdate"),
                "target_cpus": cpus}


def prepare(target, args, scenario):
    target.terminate()
    kind = scenario.get("prepare")
    if kind == "reinstall":
        target.reinstall()
    elif kind == "install-over":
        target.install_over()
    elif kind == "reinstall-purge":
        target.reinstall()
        target.purge_page_cache()
    elif kind == "prime":
        target.launch(app_environment(args, {"app_scenario": "idle"}))
        time.sleep(6)
        target.terminate()
        time.sleep(1)


def drive(target, args, scenario, actions, started_ns, log_entries):
    for at, action in actions:
        delay = at - (wall_ns() - started_ns) / 1e9
        if delay > 0:
            time.sleep(delay)
        before = wall_ns()
        if action == "launch":
            target.launch(app_environment(args, scenario))
        elif action == "background":
            target.background()
        elif action == "foreground":
            target.foreground()
        elif action == "net-down":
            network_down()
        elif action == "net-up":
            network_up()
        elif action.startswith("net-flap:"):
            # net-flap:<period ms>:<toggles>, starting with down; an even count ends up.
            _, period_ms, toggles = action.split(":")
            for toggle in range(int(toggles)):
                at_ns = wall_ns()
                (network_down if toggle % 2 == 0 else network_up)()
                log_entries.append({"action": "net-down" if toggle % 2 == 0 else "net-up", "requested_ns": at_ns,
                                    "returned_ns": wall_ns(), "flap": True})
                time.sleep(max(0, int(period_ms) / 1000 - (wall_ns() - at_ns) / 1e9))
            network_up()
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


def recording_started(path, deadline):
    """Waits for xctrace to report that it records; on a device that takes seconds after it starts."""
    while time.time() < deadline:
        try:
            if "Ctrl-C to stop" in open(path).read():
                return True
        except OSError:
            pass
        time.sleep(0.1)
    return False


def record(target, args, scenario, recipe, trace):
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
        command += ["--launch", "--", target.xctrace_target()] + launch_arguments(app_environment(args, scenario))
    if hasattr(target, "reset_instruments"):
        target.reset_instruments()
    log(" ".join(command))
    actions_log = []
    pathwatch = None
    if scenario.get("pathwatch"):
        pathwatch = subprocess.Popen([ensure_tool("pathwatch")], stdout=open(os.path.join(args.out, "path.jsonl"), "w"),
                                     stderr=subprocess.DEVNULL)
    started = wall_ns()
    xctrace_log = os.path.join(args.out, "xctrace.log")
    with open(xctrace_log, "w") as output:
        process = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT)
        driver = None
        sampler_stop = threading.Event()
        sampler = None
        if scenario.get("footprint") and target.samples_footprint:
            sampler = threading.Thread(target=sample_footprint, args=(args.out, sampler_stop), daemon=True)
            sampler.start()
        if args.device and recording_started(xctrace_log, time.time() + 60):
            # Actions run on the recording's clock, not xctrace's start, which on a device leads it by seconds.
            started = wall_ns()
        if actions:
            driver = threading.Thread(target=drive, args=(target, args, scenario, actions, started, actions_log))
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
    parser.add_argument("--device", action="store_true", help="--udid names a USB-connected iPhone, not a simulator")
    parser.add_argument("--bundle-id", default=BUNDLE_ID)
    parser.add_argument("--host", default="localhost", help="host of the fault server as the app reaches it")
    args = parser.parse_args()

    config = json.load(open(os.path.join(EVAL_DIR, "scenarios.json")))
    scenario = next(s for s in config["scenarios"] if s["id"] == args.scenario)
    recipe = config["recipes"][scenario.get("device_recipe", scenario["recipe"]) if args.device else scenario["recipe"]]
    os.makedirs(args.out, exist_ok=True)
    drives_network = any(str(action).startswith("net-") for _, action in scenario.get("drive", []))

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
        run(Device(args) if args.device else Simulator(args), args, scenario, recipe, collector, server)
    finally:
        if drives_network:
            network_up()
        if collector.poll() is None:
            collector.send_signal(signal.SIGTERM)
            try:
                collector.wait(timeout=20)
            except subprocess.TimeoutExpired:
                collector.kill()
        server.shutdown()
        server.server_close()


def app_text_segments(table_path, app):
    """Scripts/compare-app-launch-accuracy.py's text_segments, limited to this app's bundle: an
    --all-processes trace also names other apps' binaries."""
    with open(table_path, errors="replace") as table:
        contents = table.read()
    bundle = re.escape(os.path.basename(os.path.normpath(app)))
    pattern = r'<binary [^>]*load-addr="(0x[0-9a-f]+)"[^>]*path="([^"]*/%s/[^"]*)"' % bundle
    segments = []
    for load_address, image in sorted(set(re.findall(pattern, contents))):
        name = image.split(".app/", 1)[1]
        output = subprocess.run(["otool", "-l", os.path.join(app, name)], capture_output=True, text=True).stdout
        match = re.search(r"segname __TEXT\n\s+vmaddr \S+\n\s+vmsize (\S+)", output)
        if match:
            segments.append((int(load_address, 16), int(match.group(1), 16), name))
    return segments


def text_segments(out, app):
    """Each app image's __TEXT range, [load_addr, vmsize, name], read the way
    Scripts/compare-app-launch-accuracy.py reads it (binary load addresses from the trace, sizes
    from `otool`), so a scorer without otool can classify page faults. Uses the virtual-memory
    table, else time-profile when that names no app binary."""
    for schema in ("virtual-memory", "time-profile"):
        path = os.path.join(out, "tables", schema + ".xml.gz")
        if not os.path.exists(path):
            continue
        with tempfile.NamedTemporaryFile(suffix=".xml") as plain:
            with gzip.open(path, "rb") as f:
                shutil.copyfileobj(f, plain)
            plain.flush()
            segments = app_text_segments(plain.name, app)
        if segments:
            return [[address, size, name] for address, size, name in segments], schema
    return [], None


def launched_pid(out):
    """The pid xctrace launched, else (for --all-processes) the newest HackerNewsDemo process."""
    try:
        toc = ET.parse(os.path.join(out, "toc.xml")).getroot()
    except (OSError, ET.ParseError):
        return None
    for process in toc.iter("process"):
        if process.get("type") == "launched":
            return int(process.get("pid"))
    pids = [int(p.get("pid")) for p in toc.iter("process") if p.get("name") == "HackerNewsDemo" and p.get("pid")]
    return max(pids) if pids else None


def sync_signposts(out):
    """The app's `sync` events in the exported tables; none means the scenario never ran, as when a
    locked phone keeps the app from becoming active."""
    sys.path.insert(0, os.path.join(EVAL_DIR, "score"))
    import xctrace_tables
    times = set()
    for path in glob.glob(os.path.join(out, "tables", "os-signpost*.xml.gz")) + \
            glob.glob(os.path.join(out, "tables", "PointsOfInterestEvents*.xml.gz")):
        try:
            rows = xctrace_tables.load(path)
        except ET.ParseError:
            continue
        times.update(r.num("time") for r in rows
                     if r.text("subsystem") == "io.opentelemetry.instruments-eval" and r.text("name") == "sync")
    return len(times)


def collector_listening():
    try:
        connection = http.client.HTTPConnection("127.0.0.1", COLLECTOR_PORT, timeout=1)
        connection.request("GET", "/")
        connection.getresponse().read()
        return True
    except OSError:
        return False


def run(target, args, scenario, recipe, collector, server):
    for _ in range(40):
        if collector.poll() is not None:
            sys.exit("collector exited: see collector.log")
        if collector_listening():
            break
        time.sleep(0.25)
    else:
        sys.exit("collector never listened")

    prepare(target, args, scenario)
    trace = os.path.join(args.out, "run.trace")
    status, started, ended, actions = record(target, args, scenario, recipe, trace)
    if recipe.get("all_processes"):
        target.terminate()

    after = scenario.get("after")
    after_window = None
    crash_report = None
    if after:
        after_started = wall_ns()
        target.launch(app_environment(args, {"app_scenario": after}), terminate_existing=True)
        time.sleep(12)
        target.terminate()
        after_window = [after_started, wall_ns()]
        crash_report = target.copy_crash_report(started, os.path.join(args.out, "crash.ips"))
    else:
        time.sleep(2)
    if args.device:
        target.terminate()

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
        "agent_arm": os.environ.get("EVAL_AGENT_ARM", "manual"),
        "recipe": recipe, "round": args.round, "seq": args.seq, "seed": args.seed, "crash_type": args.crash_type,
        "udid": hashlib.sha256(args.udid.encode()).hexdigest() if args.device else args.udid,
        "bundle_id": args.bundle_id, "measured": args.measured, "xctrace_status": status,
        "record_started_ns": started, "record_ended_ns": ended, "after": after, "after_window_ns": after_window,
        "actions": actions, "tables": exported, "export_error": export_error, "crash_report": crash_report,
        "host": subprocess.run(["sysctl", "-n", "machdep.cpu.brand_string"], capture_output=True, text=True).stdout.strip(),
        "xcode": subprocess.run(["xcodebuild", "-version"], capture_output=True, text=True).stdout.split("\n")[0],
        "host_cpus": int(subprocess.run(["sysctl", "-n", "hw.ncpu"], capture_output=True, text=True).stdout.strip() or 0),
        "computer": os.environ.get("REVYL_COMPUTER_ID") or os.environ.get("EVAL_COMPUTER"),
        "app_sha256": hashlib.sha256(open(os.path.join(args.app, "HackerNewsDemo"), "rb").read()).hexdigest(),
        "host_model": subprocess.run(["sysctl", "-n", "hw.model"], capture_output=True, text=True).stdout.strip(),
    }
    info.update(target.describe())
    info["sync_signposts"] = sync_signposts(args.out)
    info["launched_pid"] = launched_pid(args.out)
    info["page_size"] = DEVICE_PAGE_SIZE if args.device else resource.getpagesize()
    if scenario["app_scenario"] in ("launch", "bgfg"):
        info["text_segments"], info["text_segments_source"] = text_segments(args.out, args.app)
    if not info["sync_signposts"]:
        info["failed"] = "no sync signposts in trace: the scenario never ran"
    with open(os.path.join(args.out, "run.json"), "w") as f:
        json.dump(info, f, indent=1)
    if os.environ.get("EVAL_DROP_TRACE"):
        shutil.rmtree(trace, ignore_errors=True)
    log("done %s status=%s tables=%d sync=%d" % (args.scenario, status, len(exported), info["sync_signposts"]))
    if info.get("failed"):
        sys.exit(info["failed"])


if __name__ == "__main__":
    main()
