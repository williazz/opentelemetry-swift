#!/usr/bin/env python3
"""A minimal OTLP/HTTP receiver that keeps exactly what the app sent.

Each request's wire bytes are counted in requests.jsonl, and each logs request is decoded to
OTLP JSON, one ExportLogsServiceRequest per line, in logs.jsonl. An endpoint of the form
https://<host>/r/<run-id> keeps each run's files in <out>/<run-id>, so one receiver serves runs
in parallel; requests without that prefix go to the directory last set by POST /control/run.

    pip install opentelemetry-proto
    python3 otlp_receiver.py --port 4318 --out runs/
"""
import argparse
import gzip
import json
import os
import threading
import time
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from google.protobuf import json_format
from opentelemetry.proto.collector.logs.v1 import logs_service_pb2
from opentelemetry.proto.collector.trace.v1 import trace_service_pb2

LOCK = threading.Lock()
STATE = {"dir": None}


def write(name, line, directory=None):
    with LOCK:
        directory = directory or STATE["dir"]
        os.makedirs(directory, exist_ok=True)
        with open(os.path.join(directory, name), "a") as f:
            f.write(line + "\n")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def reply(self, code, body=b"", content_type="application/x-protobuf"):
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.reply(200, json.dumps({"dir": STATE["dir"]}).encode(), "application/json")

    def do_POST(self):
        received = time.time()
        wire = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        if self.path.startswith("/control/run"):
            name = wire.decode().strip()
            with LOCK:
                STATE["dir"] = os.path.join(ARGS.out, name)
            os.makedirs(STATE["dir"], exist_ok=True)
            return self.reply(200, b"ok", "text/plain")
        run_dir = None
        if self.path.startswith("/r/"):
            _, _, run_id, rest = self.path.split("/", 3)
            run_dir = os.path.join(ARGS.out, os.path.basename(run_id))
            self.path = "/" + rest
        encoding = self.headers.get("Content-Encoding", "")
        raw = gzip.decompress(wire) if encoding == "gzip" else zlib.decompress(wire) if encoding == "deflate" else wire
        kind = "logs" if self.path.endswith("/v1/logs") else "traces" if self.path.endswith("/v1/traces") else "other"
        records = 0
        if kind == "logs":
            request = logs_service_pb2.ExportLogsServiceRequest()
            request.ParseFromString(raw)
            records = sum(len(s.log_records) for r in request.resource_logs for s in r.scope_logs)
            write("logs.jsonl", json.dumps(json_format.MessageToDict(request)), run_dir)
            response = logs_service_pb2.ExportLogsServiceResponse().SerializeToString()
        elif kind == "traces":
            request = trace_service_pb2.ExportTraceServiceRequest()
            request.ParseFromString(raw)
            write("traces.jsonl", json.dumps(json_format.MessageToDict(request)), run_dir)
            response = trace_service_pb2.ExportTraceServiceResponse().SerializeToString()
        else:
            response = b""
        write("requests.jsonl", json.dumps({"received": received, "path": self.path, "encoding": encoding,
                                             "wire_bytes": len(wire), "raw_bytes": len(raw), "records": records}), run_dir)
        self.reply(200, response)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=4318)
    parser.add_argument("--out", default="runs")
    ARGS = parser.parse_args()
    STATE["dir"] = os.path.join(ARGS.out, "default")
    ThreadingHTTPServer(("0.0.0.0", ARGS.port), Handler).serve_forever()
