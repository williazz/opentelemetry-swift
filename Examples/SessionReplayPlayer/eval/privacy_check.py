#!/usr/bin/env python3
"""Check one run's logs against the privacy expectations its scenario declares.

    python eval/privacy_check.py <run_dir> --scenario drive/scenario-privacy.json

Reads <run_dir>/{logs.jsonl,run.json}; writes <run_dir>/eval/privacy.json and exits 1 when an
expectation fails. Expectations, under the scenario's "privacy" key:

- never_sent: strings that must not appear anywhere in the exported logs, under any masking.
- sent_unmasked_when_masking_is_none: strings that must appear when the run's masking is none,
  which shows the check would have seen them, and must not appear when it is all or the SDK's
  default (run.py --arm default).
- typed_by_keyboard_taps: text the named keyboard taps produce in a field, which shows the taps
  reached the keyboard.
- no_touches_during: steps during which replay must record no touch sample and no click.
  Steps that tap without a sensitive field editing serve as controls and must record touches,
  except under the SDK's default privacy, which records no touch sample at all.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path
from typing import Any

STEP_SLACK_MS: int = 300
CLICK_EVENTS: frozenset[str] = frozenset({"app.screen.click", "app.widget.click"})


def log_records(logs_path: Path) -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    for line in logs_path.read_text().splitlines():
        for resource_logs in json.loads(line).get("resourceLogs", []):
            for scope_logs in resource_logs.get("scopeLogs", []):
                records.extend(scope_logs.get("logRecords", []))
    return records


def touch_times_ms(records: list[dict[str, Any]]) -> tuple[list[int], list[int]]:
    """Touch-sample times from replay bodies, and click-event times."""
    samples: list[int] = []
    clicks: list[int] = []
    for record in records:
        name = record.get("eventName", "")
        if name in CLICK_EVENTS:
            clicks.append(int(record["timeUnixNano"]) // 1_000_000)
        elif name.startswith("session.replay."):
            body = json.loads(record.get("body", {}).get("stringValue") or "{}")
            samples.extend(int(touch[0]) for touch in body.get("tch", []))
    return samples, clicks


def check(run_dir: Path, scenario: dict[str, Any]) -> dict[str, Any]:
    expectations: dict[str, Any] = scenario["privacy"]
    run: dict[str, Any] = json.loads((run_dir / "run.json").read_text())
    raw = (run_dir / "logs.jsonl").read_text()
    records = log_records(run_dir / "logs.jsonl")
    samples, clicks = touch_times_ms(records)
    steps = {step["name"]: step for step in run["steps"]}

    def touches_in(step_name: str) -> dict[str, int]:
        step = steps[step_name]
        low, high = step["t_epoch_ms"] - STEP_SLACK_MS, step["done_epoch_ms"] + STEP_SLACK_MS
        return {"samples": sum(low <= t <= high for t in samples), "clicks": sum(low <= t <= high for t in clicks)}

    leaked = [value for value in expectations.get("never_sent", []) if value in raw]
    unmasked = run.get("masking") == "none"
    masked = run.get("masking") in ("all", "default")
    by_default = run.get("masking") == "default"
    visible = {value: value in raw for value in expectations.get("sent_unmasked_when_masking_is_none", [])}
    typed = expectations.get("typed_by_keyboard_taps")
    quiet_steps = expectations.get("no_touches_during", [])
    quiet = {name: touches_in(name) for name in quiet_steps}
    controls = {step["name"]: touches_in(step["name"]) for step in run["steps"]
                if step["action"] == "tap" and step["name"] not in quiet_steps}

    failures: list[str] = [f"sent: {value}" for value in leaked]
    if unmasked:
        failures += [f"missing although unmasked: {value}" for value, seen in visible.items() if not seen]
    if masked:
        failures += [f"sent although masked: {value}" for value, seen in visible.items() if seen]
    if typed and unmasked and typed["field_text"] not in raw:
        failures.append(f"keyboard taps did not reach the field: {typed['field_text']}")
    failures += [f"touches recorded during {name}: {counts}" for name, counts in quiet.items() if any(counts.values())]
    if by_default:
        failures += [f"touch samples recorded under default privacy: {len(samples)}"] if samples else []
    else:
        failures += [f"control step recorded no touch: {name}" for name, counts in controls.items() if not counts["samples"]]
    return {"run_id": run["run_id"], "masking": run.get("masking"), "records": len(records),
            "never_sent_found": leaked, "unmasked_values_seen": visible,
            "keyboard_text_seen": (typed["field_text"] in raw) if typed else None,
            "touches_during_quiet_steps": quiet, "touches_during_control_steps": controls,
            "touch_samples": len(samples), "clicks": len(clicks),
            "failures": failures, "passed": not failures}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("run_dir", type=Path)
    parser.add_argument("--scenario", type=Path, required=True)
    args = parser.parse_args()
    result = check(args.run_dir, json.loads(args.scenario.read_text()))
    out = args.run_dir / "eval"
    out.mkdir(exist_ok=True)
    (out / "privacy.json").write_text(json.dumps(result, indent=1) + "\n")
    print(json.dumps(result, indent=1))
    sys.exit(0 if result["passed"] else 1)


if __name__ == "__main__":
    main()
