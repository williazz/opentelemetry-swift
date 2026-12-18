import argparse
import contextlib
import gzip
import hashlib
import http.server
import ipaddress
import json
import secrets
import shutil
import subprocess
import tempfile
import threading
import time
from pathlib import Path
from xml.etree import ElementTree as ET

from plan import schedule, tables


def arguments(arm, scenario, base):
    mode = "manual" if arm == "aa" else arm
    args = ["-GateArm", mode, "-GateScenario", scenario, "-GateBase", base]
    if mode in ("launcher", "autostart"):
        args += [
            "-OTEL_EXPORTER_OTLP_ENDPOINT",
            base,
            "-OTEL_SERVICE_NAME",
            "MainGate",
            "-OTEL_INSTRUMENTATION_SESSIONS_RESTORE_PERSISTED_SESSION",
            "false",
            "-OTEL_INSTRUMENTATION_APP_HANG_RECORDS_HANGS_WHILE_TRACED",
            "true",
            "-OTEL_INSTRUMENTATION_APP_HANG_JITTER_BUSY_RATE",
            "0.5",
            "-OTEL_INSTRUMENTATION_CRASH_ENABLED",
            "false",
        ]
    return args


class Receiver(http.server.BaseHTTPRequestHandler):
    timeout = 10

    def log_message(self, *args):
        pass

    def reply(self, data=b""):
        self.send_response(200)
        self.send_header("Content-Type", "application/x-protobuf")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path not in [f"/{self.server.key}/get/{i}" for i in range(1, 5)]:
            return self.send_error(404)
        self.server.record({"get": int(self.path[-1])})
        self.reply(bytes(256))

    def do_POST(self):
        family = self.path.split("/")[-1]
        size = int(self.headers.get("Content-Length", "0"))
        if family not in ("traces", "logs", "metrics") or self.path != f"/{self.server.key}/v1/{family}":
            return self.send_error(404)
        if not 0 < size <= 16_000_000:
            return self.send_error(400)
        data = self.rfile.read(size)
        if len(data) != size:
            return self.send_error(400)
        self.server.record({"family": family, "bytes": size, "sha256": hashlib.sha256(data).hexdigest()}, data)
        self.reply()


@contextlib.contextmanager
def receive(host, port, root):
    lock = threading.Lock()
    ledger = []

    def record(entry, body=None):
        with lock:
            entry["at"] = time.time()
            if body is not None:
                (root / f"{len(ledger)}.pb").write_bytes(body)
            ledger.append(entry)

    with http.server.ThreadingHTTPServer((host, port), Receiver) as server:
        server.key = secrets.token_hex(12)
        server.record = record
        thread = threading.Thread(target=server.serve_forever)
        thread.start()
        try:
            yield f"http://{host}:{server.server_port}/{server.key}"
        finally:
            server.shutdown()
            thread.join()
            (root / "requests.json").write_text(json.dumps(ledger))


def command(*args, timeout=180):
    return subprocess.check_output(["xcrun", *args], timeout=timeout, stderr=subprocess.PIPE)


def recorder_events(data):
    markers = {
        b"starting recording": "starting",
        b"launching process:": "launch requested",
        b"ctrl-c to stop the recording": "recording active",
        b"recording completed": "recording complete",
        b"saving output file": "saving",
        b"output file saved": "saved",
        b"failed to launch": "launch error",
        b"failed to start": "start error",
        b"waiting for device to boot": "boot wait",
        b"timed out waiting for device to boot": "boot timeout",
        b"device is locked": "locked",
        b"device disconnected": "disconnect",
        b"device discovery": "discovery",
        b"error": "error",
        b"warning": "warning",
    }
    data = (data or b"").lower()
    return {label: count for marker, label in markers.items() if (count := data.count(marker))}


def run_recorder(trace, *args, timeout):
    start = time.monotonic()
    try:
        return command("xctrace", "record", *args, timeout=timeout)
    except (subprocess.TimeoutExpired, subprocess.CalledProcessError) as error:
        report = {
            "result": type(error).__name__,
            "exit_code": getattr(error, "returncode", None),
            "elapsed_s": round(time.monotonic() - start, 3),
            "stdout": recorder_events(error.stdout),
            "stderr": recorder_events(error.stderr),
            "trace_created": trace.exists(),
        }
        (trace.parent / "recorder.json").write_text(json.dumps(report))
        raise


def extract(trace, root, scenario):
    selectors = {
        "os-signpost": '[@target-pid="SINGLE"][not(@subsystem)][not(@category)]',
        "OSSignpostIntervals": (
            '[contains(@swift-table,"categories: Set([])")]'
            '[contains(@swift-table,"mustTargetAllProcesses: false")]'
        ),
    }

    def export(schema):
        xpath = f'/trace-toc/run[@number="1"]/data/table[@schema="{schema}"]'
        xpath += selectors.get(schema, "")
        data = command("xctrace", "export", "--input", trace, "--xpath", xpath)
        (root / (schema + ".xml.gz")).write_bytes(gzip.compress(data, compresslevel=1))
        nodes = ET.fromstring(data).findall(".//node")
        if not nodes:
            raise ValueError(f"missing {schema} node")
        if schema in selectors and len(nodes) != 1:
            raise ValueError(f"ambiguous {schema} table")
        if any(node.find("schema") is None for node in nodes):
            raise ValueError(f"missing {schema} schema")
        return schema, sum(len(node.findall("row")) for node in nodes)

    toc = command("xctrace", "export", "--input", trace, "--toc")
    tree = ET.fromstring(toc)
    (pid,) = [int(p.get("pid")) for p in tree.iter("process") if p.get("type") == "launched"]
    schemas = {t.get("schema") for t in tree.iter("table")}
    names = ["OSSignpostIntervals" if t == "os-signpost-interval" else t for t in tables(scenario)]
    if set(names) - schemas:
        raise ValueError(f"missing tables {set(names) - schemas}")
    counts = dict(map(export, names))
    counts["os-signpost-interval"] = counts.pop("OSSignpostIntervals")
    (root / "OSSignpostIntervals.xml.gz").rename(root / "os-signpost-interval.xml.gz")
    return pid, counts


@contextlib.contextmanager
def recording(path, phase):
    folder = Path(tempfile.mkdtemp(prefix=f".{path.name}-", dir=path.parent))
    yield folder / "gate.trace"
    if phase != "pilot":
        shutil.rmtree(folder)


def record(opts, row, path):
    scenario, arm = row["scenario"], row["arm"]
    seconds = 76 if scenario == "tour" else 21
    instruments = ["os_signpost", "Hangs"]
    if scenario == "tour":
        instruments += ["Hitches", "Activity Monitor"]
    with recording(path, row["phase"]) as trace:
        with receive(opts.host, opts.port, path) as base:
            args = arguments(arm, scenario, base)
            run_recorder(
                trace,
                "--no-prompt",
                "--template",
                "Time Profiler",
                *(x for i in instruments for x in ("--instrument", i)),
                "--device",
                opts.device,
                "--time-limit",
                f"{seconds}s",
                "--output",
                trace,
                "--launch",
                "--",
                opts.bundle,
                *args,
                timeout=seconds + 120,
            )
        pid, counts = extract(trace, path, scenario)
        hashes = {file.name: hashlib.sha256(file.read_bytes()).hexdigest() for file in path.iterdir()}
        receipt = dict(row, pid=pid, rows=counts, executable=opts.sha, bundle=opts.bundle, hashes=hashes)
        (path / "receipt.json").write_text(json.dumps(receipt))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("--device", required=True)
    parser.add_argument("--bundle", required=True)
    parser.add_argument("--host", required=True)
    parser.add_argument("--port", default=4400, type=int)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--phase", choices=("pilot", "fidelity", "cost"), required=True)
    opts = parser.parse_args()
    if (
        hashlib.sha256(opts.device.encode()).hexdigest()
        != "8cd41d3ee5652ae5df29c520876ec228dacd4c035b54d13d96982251c4aa6dde"
    ):
        parser.error("not the registered lab device")
    address = ipaddress.IPv4Address(opts.host)
    if not address.is_private or address.is_unspecified or address.is_loopback:
        parser.error("use the private lab interface address")
    opts.sha = hashlib.sha256((opts.app / "MainGate").read_bytes()).hexdigest()
    for row in schedule(opts.phase):
        path = opts.root / row["id"]
        if (path / "receipt.json").exists():
            continue
        path.mkdir(mode=0o700, parents=True)
        print(time.strftime("%FT%TZ", time.gmtime()), row["id"], flush=True)
        try:
            record(opts, row, path)
        except (ValueError, subprocess.SubprocessError, OSError, ET.ParseError) as e:
            reason = str(e) if isinstance(e, ValueError) else type(e).__name__
            (path / "invalid").write_text(reason)
            raise SystemExit(f"{row['id']} invalid: {reason}") from None


if __name__ == "__main__":
    main()
