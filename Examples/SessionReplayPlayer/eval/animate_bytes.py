"""Raw and gzipped bytes of a run's otel.animate (or --tag) events, against the session's raw bytes.

    python eval/animate_bytes.py [--tag otel.asset] <run_dir> [<run_dir> ...]

Session raw bytes are the UTF-8 bytes of every log record body in logs.jsonl. Tag bytes are the UTF-8 bytes of each
custom event with that tag in the session.replay.web bodies' "ev" lists (or their "ep" chunks, joined), serialized
compactly. The share is
tag / (session - tag): what the events add to the session. Prints one JSON object per run.
"""

import gzip
import json
import sys
from pathlib import Path


def compact(value: object) -> bytes:
    return json.dumps(value, separators=(",", ":"), ensure_ascii=False).encode()


def measure(run_dir: Path, tag: str = "otel.animate") -> dict[str, object]:
    session_bytes = 0
    events: list[bytes] = []
    chunks: dict[tuple[int, int], list[str]] = {}

    def collect(listed: list[dict[str, object]]) -> None:
        for event in listed:
            data = event.get("data")
            if event.get("type") == 5 and isinstance(data, dict) and data.get("tag") == tag:
                events.append(compact(event))

    with open(run_dir / "logs.jsonl", encoding="utf-8") as logs:
        for line in logs:
            for resource in json.loads(line)["resourceLogs"]:
                for scope in resource["scopeLogs"]:
                    for record in scope["logRecords"]:
                        body: str = record.get("body", {}).get("stringValue", "")
                        session_bytes += len(body.encode())
                        if not body.startswith("{") or '"wv"' not in body:
                            continue
                        parsed = json.loads(body)
                        if "ck" in parsed:
                            index, count = parsed["ck"]
                            parts = chunks.setdefault((parsed["wv"], parsed["ts"]), [])
                            parts.append(parsed["ep"])
                            if index == count - 1:
                                collect(json.loads("".join(chunks.pop((parsed["wv"], parsed["ts"])))))
                        elif tag in body:
                            collect(parsed.get("ev", []))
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
    arguments = sys.argv[1:]
    chosen_tag = "otel.animate"
    if arguments[:1] == ["--tag"]:
        chosen_tag, arguments = arguments[1], arguments[2:]
    for argument in arguments:
        print(json.dumps({"tag": chosen_tag, **measure(Path(argument), chosen_tag)}))
