import gzip
import hashlib
import json

from opentelemetry.proto.collector.logs.v1.logs_service_pb2 import (
    ExportLogsServiceRequest,
)
from opentelemetry.proto.collector.metrics.v1.metrics_service_pb2 import (
    ExportMetricsServiceRequest,
)
from opentelemetry.proto.collector.trace.v1.trace_service_pb2 import (
    ExportTraceServiceRequest,
)


def require(ok, message):
    if not ok:
        raise ValueError(message)


def typed(value):
    kind = value.WhichOneof("value")
    require(kind is not None, "empty AnyValue")
    return kind, getattr(value, kind)


def attrs(values):
    result = {item.key: typed(item.value) for item in values}
    require(len(result) == len(values), "duplicate attribute key")
    return result


def decode(family, data):
    if data.startswith(b"\x1f\x8b"):
        data = gzip.decompress(data)
    if family == "metrics":
        for group in ExportMetricsServiceRequest.FromString(data).resource_metrics:
            for scope in group.scope_metrics:
                for metric in scope.metrics:
                    kind = metric.WhichOneof("data")
                    require(kind in ("gauge", "sum", "histogram"), f"unsupported metric {metric.name}")
                    for point in getattr(metric, kind).data_points:
                        value = ("histogram", point) if kind == "histogram" else typed(point)
                        yield (
                            "metric",
                            scope.scope.name,
                            metric.name,
                            attrs(group.resource.attributes),
                            attrs(point.attributes),
                            value,
                            (kind, point.time_unix_nano),
                        )
    elif family == "logs":
        for group in ExportLogsServiceRequest.FromString(data).resource_logs:
            for scope in group.scope_logs:
                for log in scope.log_records:
                    yield (
                        "log",
                        scope.scope.name,
                        log.event_name,
                        attrs(group.resource.attributes),
                        attrs(log.attributes),
                        typed(log.body) if log.HasField("body") else None,
                        log.time_unix_nano,
                    )
    else:
        require(family == "traces", "unknown batch")
        for group in ExportTraceServiceRequest.FromString(data).resource_spans:
            for scope in group.scope_spans:
                for span in scope.spans:
                    yield (
                        "span",
                        scope.scope.name,
                        span.name,
                        attrs(group.resource.attributes),
                        attrs(span.attributes),
                        span.start_time_unix_nano,
                        span.end_time_unix_nano,
                    )


def batches(root, row):
    requests = json.loads((root / "requests.json").read_text())
    gets = sorted(r["get"] for r in requests if "get" in r)
    require(gets == ([1, 2, 3, 4] if row["scenario"] == "network" else []), "server GET ledger")
    families, records, files = [], [], set()
    for i, item in enumerate(requests):
        if "get" in item:
            continue
        path = root / f"{i}.pb"
        files.add(path)
        data = path.read_bytes()
        require(
            len(data) == item["bytes"] and hashlib.sha256(data).hexdigest() == item["sha256"], f"bad batch {i}"
        )
        batch = list(decode(item["family"], data))
        require(batch, f"empty batch {i}")
        item["last_ns"] = max(r[6][1] if r[0] == "metric" else r[6] for r in batch)
        families.append(item["family"])
        records.extend(batch)
    require(files == set(root.glob("*.pb")), "batch ledger mismatch")
    expected = set() if row["arm"] == "off" else {"logs", "metrics", "traces"}
    require(set(families) == expected, "missing or unexpected batch family")
    if expected:
        require(families.count("metrics") == 1, "metric batch count")
        for family in ("logs", "traces"):
            require(families.count(family) >= 2, f"missing {family} export window")
    return records, requests
