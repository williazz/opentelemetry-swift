#!/usr/bin/env python3
"""Adds the eval's scheduler trace (SESSION_REPLAY_TRACE=on, emitted as session.replay.trace log records)
to an opentelemetry-swift checkout, so any SDK ref can be traced the same way. Each insertion is anchored
on one source line that must occur exactly once; if any anchor is missing or ambiguous, or the checkout
already has a ReplayTrace.swift, it changes nothing and exits 1. The layer-change counter hooks the
UIKit change monitor, which 1235fede removed; it applies when all of its anchors exist, is skipped when
none do (the trace then reports 0 layer changes), and fails like any other edit when only some do.

    eval/ci/trace/inject.py <sdk-checkout>
"""
from __future__ import annotations

import re
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = Path("Sources/Instrumentation/SessionReplay")
PIPELINE = ROOT / "Core/ReplayPipeline.swift"
UIKIT_INIT = ROOT / "UIKit/SessionReplayInstrumentation+UIKit.swift"
UIKIT_SOURCE = ROOT / "UIKit/UIKitCaptureSource.swift"

# (file, anchor line, then the first line after it matching this (or None), "before" | "after" | "replace", text)
EDITS: list[tuple[Path, str, str | None, str, str]] = [
    (PIPELINE, "lock.withLock { isRunning = true }", None, "after",
     "ReplayTrace.shared?.watch(captureQueue: captureQueue)\nReplayTrace.shared?.note(\"start\")"),
    (PIPELINE, "func stop() {", None, "after", "ReplayTrace.shared?.note(\"stop\")"),
    (PIPELINE, "captureQueue.async { [recorder] in recorder.addTouches(touches) }", None, "before",
     "ReplayTrace.shared?.note(\"touch\", (delay ?? -1) * 1000, Double(touches.count))"),
    (PIPELINE, "guard isRunning, scheduler.changed(at: now) else { return nil }", "if let delay { scheduleTick(after: delay) }",
     "before", "ReplayTrace.shared?.note(\"changed\", (delay ?? -1) * 1000)"),
    (PIPELINE, "if let retry = wait.retry { scheduleTick(after: retry) }", None, "before",
     "ReplayTrace.shared?.note(\"waits\", (wait.retry ?? -1) * 1000)"),
    (PIPELINE, "let duration = uptime() - start", None, "after",
     "ReplayTrace.shared?.walked(startedAt: start, ms: duration * 1000, mode: RunLoop.main.currentMode?.rawValue ?? \"none\")"),
    (PIPELINE, "captureQueue.async { [self] in", None, "after",
     "let cqStart = uptime()\nReplayTrace.shared?.note(\"cqStart\", (cqStart - start) * 1000)"),
    (PIPELINE, "let resources = capture.finish?(&capture.wireframes) ?? []", None, "after",
     "ReplayTrace.shared?.note(\"cqFinish\", (uptime() - cqStart) * 1000, Double(resources.count))"),
    (PIPELINE, "return isRunning && (moved || resumes)", "if let delay { scheduleTick(after: delay) }", "before",
     "ReplayTrace.shared?.note(capture == nil ? \"cqNil\" : changed ? \"cqChanged\" : \"cqSame\", (delay ?? -1) * 1000, (uptime() - cqStart) * 1000)"),
    (PIPELINE, "scheduleOnMain(delay) { [weak self] in", None, "before",
     "ReplayTrace.shared?.note(\"sched\", delay * 1000, Double(token))\nlet due = uptime() + delay"),
    (PIPELINE, "let shouldWalk = lock.withLock { isRunning && generation == token }", None, "after",
     "ReplayTrace.shared?.note(shouldWalk ? \"fire\" : \"stale\", (uptime() - due) * 1000, Double(token))"),
    (UIKIT_INIT, "sessionManager: SessionManager? = nil) {", None, "after",
     "ReplayTrace.appState = {\n  guard pthread_main_np() != 0 else { return \"\" }\n  return MainActor.assumeIsolated {\n"
     "    switch UIApplication.shared.applicationState {\n    case .active: \"active\"\n    case .inactive: \"inactive\"\n"
     "    case .background: \"background\"\n    @unknown default: \"unknown\"\n    }\n  }\n}"),

]
CHANGE_MONITOR_EDITS: list[tuple[Path, str, str | None, str, str]] = [
    (UIKIT_SOURCE, "if config.walksOnChange || config.samplesScrolling {", None, "replace",
     "if config.walksOnChange || config.samplesScrolling || ReplayTrace.shared != nil {"),
    (UIKIT_SOURCE, "private func layersChanged() {", None, "after", "ReplayTrace.shared?.layerChanged()"),
]


def find_one(lines: list[str], text: str, start: int, path: Path) -> int:
    hits = [i for i in range(start, len(lines)) if lines[i].strip().startswith(text)]
    if start == 0 and len(hits) != 1:
        raise ValueError(f"{path}: anchor {text!r} occurs {len(hits)} times")
    if not hits:
        raise ValueError(f"{path}: no {text!r} after line {start + 1}")
    return hits[0]


def locate(files: dict[Path, list[str]], edit: tuple[Path, str, str | None, str, str]) -> tuple[Path, int, str, str]:
    path, anchor, then, where, text = edit
    lines = files[path]
    i = find_one(lines, anchor, 0, path)
    if then:
        i = find_one(lines, then, i + 1, path)
    return path, i, where, text


def main() -> None:
    checkout = Path(sys.argv[1])
    if (checkout / ROOT / "Core/ReplayTrace.swift").exists():
        sys.exit(f"{checkout} already has ReplayTrace.swift")
    files = {path: (checkout / path).read_text().split("\n") for path in {e[0] for e in EDITS + CHANGE_MONITOR_EDITS}}
    try:
        targets = [locate(files, edit) for edit in EDITS]
        present = [any(line.strip().startswith(anchor) for line in files[path]) for path, anchor, *_ in CHANGE_MONITOR_EDITS]
        if all(present):
            targets += [locate(files, edit) for edit in CHANGE_MONITOR_EDITS]
        elif any(present):
            raise ValueError(f"{UIKIT_SOURCE}: only some change-monitor anchors exist")
    except ValueError as error:
        sys.exit(f"trace does not apply: {error}")
    for path, i, where, text in sorted(targets, key=lambda t: (str(t[0]), -t[1])):
        lines = files[path]
        model = next(line for line in lines[i + 1:] if line.strip()) if where == "after" else lines[i]
        indent = re.match(r"\s*", model).group(0)
        block = [indent + line if line else line for line in text.split("\n")]
        if where == "replace":
            lines[i:i + 1] = block
        else:
            at = i + 1 if where == "after" else i
            lines[at:at] = block
    for path, lines in files.items():
        (checkout / path).write_text("\n".join(lines))
    shutil.copy(HERE / "ReplayTrace.swift", checkout / ROOT / "Core/ReplayTrace.swift")
    print(f"traced {checkout}")


if __name__ == "__main__":
    main()
