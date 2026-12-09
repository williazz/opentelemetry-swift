"""Raw and gzipped bytes of a run's otel.animate events, against the session's raw bytes.

    python eval/animate_bytes.py <run_dir> [<run_dir> ...]

Session raw bytes are the UTF-8 bytes of every log record body in logs.jsonl. Animate bytes are the UTF-8 bytes of
each otel.animate custom event in the session.replay.web bodies' "ev" lists, serialized compactly. The share is
animate / (session - animate): what the events add to the session. Prints one JSON object per run.
"""

import gzip
import json
import sys
from pathlib import Path


def compact(value: object) -> bytes:
    return json.dumps(value, separators=(",", ":"), ensure_ascii=False).encode()


def measure(run_dir: Path) -> dict[str, object]:
    session_bytes = 0
    events: list[bytes] = []
    with open(run_dir / "logs.jsonl", encoding="utf-8") as logs:
        for line in logs:
            for resource in json.loads(line)["resourceLogs"]:
                for scope in resource["scopeLogs"]:
                    for record in scope["logRecords"]:
                        body: str = record.get("body", {}).get("stringValue", "")
                        session_bytes += len(body.encode())
                        if "otel.animate" not in body:
                            continue
                        for event in json.loads(body).get("ev", []):
                            if event.get("type") == 5 and event.get("data", {}).get("tag") == "otel.animate":
                                events.append(compact(event))
    animate_bytes = sum(len(event) for event in events)
    return {
        "run": run_dir.name,
        "events": len(events),
        "animate_bytes": animate_bytes,
        "animate_gzip_bytes": len(gzip.compress(b",".join(events), compresslevel=6, mtime=0)) if events else 0,
        "session_bytes": session_bytes,
        "share": animate_bytes / (session_bytes - animate_bytes),
    }


if __name__ == "__main__":
    for argument in sys.argv[1:]:
        print(json.dumps(measure(Path(argument))))
