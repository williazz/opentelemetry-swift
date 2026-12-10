#!/usr/bin/env python3
"""Drives one scripted HackerNewsDemo run on a Revyl iOS simulator and collects both media.

For each run it starts a device session with the replay build, points the app's OTLP exporter at a
receiver (otlp_receiver.py behind a public tunnel), plays scenario.json step by step while polling
device performance, stops the session, and downloads the Revyl recording and action timeline.

    python3 run.py --build-version-id <id> --endpoint https://<tunnel> --arm replay --run-id r01 --out runs/

A scenario may list app-specific launch settings as "launch_env": ["KEY=VALUE", ...], such as a
flag that keeps a seasonal modal from covering the scripted taps; they go before --launch-env.

Outputs in runs/<run-id>/: logs.jsonl and requests.jsonl (from the receiver), run.json (steps with
host times), perf.jsonl, revyl/timeline.json and recording.mp4.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def revyl(*args, timeout=180):
    result = subprocess.run(["revyl", *args], capture_output=True, text=True, timeout=timeout)
    if result.returncode != 0:
        raise RuntimeError(f"revyl {' '.join(args[:3])} failed: {result.stderr.strip()[-400:]}")
    return result.stdout


def now_ms():
    return int(time.time() * 1000)


def hierarchy_elements(sid):
    """(type, label, enabled, frame) for every labelled element in the device's UI hierarchy."""
    path = os.path.join("/tmp", f"hierarchy-{sid}.json")
    revyl("device", "hierarchy", "--session-id", sid, "--out", path, timeout=60)
    found = []

    def walk(node):
        if isinstance(node, list):
            for child in node:
                walk(child)
        elif isinstance(node, dict):
            if node.get("AXLabel"):
                enabled = node.get("enabled", True) and "NotEnabled" not in (node.get("traits") or [])
                found.append((node.get("type"), node["AXLabel"], enabled, node.get("frame") or {}))
            walk(node.get("children") or [])

    walk(json.load(open(path)))
    return found


def element_ready(sid, spec, point=None):
    for kind, label, enabled, frame in hierarchy_elements(sid):
        if label != spec["label"] or (spec.get("type") and kind != spec["type"]) or not enabled:
            continue
        if point is None or (frame.get("x", 0) <= point[0] <= frame.get("x", 0) + frame.get("width", 0)
                             and frame.get("y", 0) <= point[1] <= frame.get("y", 0) + frame.get("height", 0)):
            return True
    return False


def wait_until(predicate, timeout_s, interval_s=0.5):
    deadline = time.time() + timeout_s
    while True:
        try:
            if predicate():
                return True
        except (RuntimeError, ValueError, OSError, subprocess.TimeoutExpired) as e:
            print("hierarchy check failed:", e, file=sys.stderr)
        if time.time() >= deadline:
            return False
        time.sleep(interval_s)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--build-version-id", required=True)
    p.add_argument("--endpoint", required=True, help="public URL of the OTLP receiver")
    p.add_argument("--arm", choices=["replay", "off", "private"], default="replay")
    p.add_argument("--masking", default="none")
    p.add_argument("--images", default="content")
    p.add_argument("--run-id", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--scenario", default=os.path.join(HERE, "scenario.json"))
    p.add_argument("--device-model", default=None)
    p.add_argument("--launch-env", action="append", default=[],
                   help="extra KEY=VALUE for the app, after the scenario's own launch_env list")
    p.add_argument("--label", help="arm name recorded in run.json instead of --arm, such as c0 or c1")
    a = p.parse_args()
    if a.arm == "private":
        a.masking, a.images = "all", "placeholder"

    run_dir = os.path.abspath(os.path.join(a.out, a.run_id))
    os.makedirs(run_dir, exist_ok=True)
    scenario = json.load(open(a.scenario))

    env = [f"OTEL_EXPORTER_OTLP_ENDPOINT={a.endpoint.rstrip('/')}/r/{a.run_id}", f"SESSION_REPLAY_TEXT_MASKING={a.masking}",
           f"SESSION_REPLAY_IMAGES={a.images}", f"SESSION_REPLAY={'off' if a.arm == 'off' else 'on'}",
           # Touches are off by default; the eval turns them on because it aligns on touch-down times.
           "SESSION_REPLAY_TOUCHES=on", *scenario.get("launch_env", []), *a.launch_env]
    start_args = ["device", "start", "--platform", "ios", "--build-version-id", a.build_version_id, "--open=false",
                  "--computer=none", "--json", "--timeout", "900", "--intent", "session replay eval run"]
    if a.device_model:
        start_args += ["--device-model", a.device_model]
    for e in env:
        start_args += ["--launch-env", e]
    requested = now_ms()
    session = json.loads(revyl(*start_args, timeout=600))
    sid = session["session_id"]
    record = {"run_id": a.run_id, "arm": a.label or a.arm, "replay_arm": a.arm, "launch_env": a.launch_env, "session_id": sid, "build_version_id": a.build_version_id,
              "device_model": session.get("device_model"), "os_version": session.get("os_version"),
              "viewport_points": [session.get("screen_width"), session.get("screen_height")],
              "start_requested_epoch_ms": requested, "device_ready_epoch_ms": now_ms(), "started_at": session.get("started_at"),
              "masking": a.masking, "images": a.images, "scenario": scenario["name"], "video_start_epoch_ms": None, "steps": []}
    perf_file = open(os.path.join(run_dir, "perf.jsonl"), "w")
    perf = subprocess.Popen(["revyl", "device", "perf", "--session-id", sid, "--interval", "1s", "--json"],
                            stdout=perf_file, stderr=subprocess.DEVNULL)
    try:
        for step in scenario["steps"]:
            action = step["action"]
            waited = None
            if step.get("wait_for"):
                spec = step["wait_for"]
                waited = wait_until(lambda: element_ready(sid, spec, (step["x"], step["y"])), spec.get("timeout", 20))
            t0 = now_ms()
            if action == "tap":
                revyl("device", "tap", "--session-id", sid, "--x", str(step["x"]), "--y", str(step["y"]), "--json")
                confirm = step.get("confirm")
                if confirm and not wait_until(lambda: element_ready(sid, confirm), confirm.get("timeout", 4)):
                    record["steps"].append({"t_epoch_ms": t0, "done_epoch_ms": now_ms(), "action": action,
                                            "name": step["name"], "screen_label": step["screen"], "unconfirmed": True})
                    t0 = now_ms()
                    revyl("device", "tap", "--session-id", sid, "--x", str(step["x"]), "--y", str(step["y"]), "--json")
                    record.setdefault("retried_steps", []).append(step["name"])
            elif action == "swipe":
                revyl("device", "swipe", "--session-id", sid, "--x", str(step["x"]), "--y", str(step["y"]),
                      "--direction", step["direction"], "--duration", str(step.get("duration", 400)), "--json")
            elif action == "type":
                revyl("device", "type", "--session-id", sid, "--x", str(step["x"]), "--y", str(step["y"]),
                      "--text", step["text"], "--json")
            elif action == "type_keys":
                keystrokes = []
                for char in step["text"]:
                    revyl("device", "type", "--session-id", sid, "--x", str(step["x"]), "--y", str(step["y"]),
                          "--text", char, "--clear-first=false", "--json")
                    keystrokes.append({"char": char, "done_epoch_ms": now_ms()})
                    time.sleep(step.get("key_wait", 0.25))
            elif action == "wait":
                pass
            else:
                raise ValueError(action)
            t1 = now_ms()
            record["steps"].append({"t_epoch_ms": t0, "done_epoch_ms": t1, "action": action, "name": step["name"],
                                    "screen_label": step["screen"],
                                    **({"wait_for_found": waited} if waited is not None else {}),
                                    **({"keystrokes": keystrokes} if action == "type_keys" else {})})
            time.sleep(step.get("wait", 2))
        time.sleep(scenario.get("flush_wait", 8))
        record["end_epoch_ms"] = now_ms()
    finally:
        perf.terminate()
        perf_file.close()
        for _ in range(3):
            try:
                if json.loads(revyl("device", "stop", "--session-id", sid, "--json")).get("stopped", True):
                    break
            except Exception as e:
                print("stop failed:", e, file=sys.stderr)
            time.sleep(5)
        json.dump(record, open(os.path.join(run_dir, "run.json"), "w"), indent=1)
        open(os.path.join(run_dir, "logs.jsonl"), "a").close()

    out = os.path.join(run_dir, "revyl")
    revyl("session", "download", sid, "--no-clips", "--include-full-video", "--output-directory", out, "--json", timeout=1900)
    video = os.path.join(out, "video.mp4")
    if os.path.exists(video):
        shutil.copy(video, os.path.join(run_dir, "recording.mp4"))
    print(json.dumps({"run_id": a.run_id, "session_id": sid, "dir": run_dir}))


if __name__ == "__main__":
    main()
