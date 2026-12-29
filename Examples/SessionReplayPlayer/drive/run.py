#!/usr/bin/env python3
"""Drives one scripted HackerNewsDemo run on a Revyl iOS simulator and collects both media.

For each run it starts a device session with the replay build, points the app's OTLP exporter at a
receiver (otlp_receiver.py behind a public tunnel), plays scenario.json step by step while polling
device performance, stops the session, and downloads the Revyl recording and action timeline.

    python3 run.py --build-version-id <id> --endpoint https://<tunnel> --arm replay --run-id r01 --out runs/

A scenario may list app-specific launch settings as "launch_env": ["KEY=VALUE", ...], such as a
flag that keeps a seasonal modal from covering the scripted taps; they go before --launch-env.

After a step's wait, "dismiss": {"title": "...", "label": "...", "id": "..."} taps the unique
enabled iOS button with that label and identifier only when the sheet title is present. The
step's expectation still runs. A tap with "label" instead of coordinates requires an exact button.

A scenario may list "prepare": commands (argv lists, run in the scenario's directory) that put the app's
server in a fixed state before the session starts, such as clearing a shared demo account's resume
positions. run.json records their output; a failing command fails the run before any session starts.

A step may check that it landed: "expect": {"words": [...]} (any of them on screen), {"screen": label}
(the screen classifier of the scenario's "screens" file, a path beside the scenario) and {"regex": pattern}
(matched against the OCR text) and {"art": [[x, y, w, h], ...]} (each box, in points, shows loaded artwork rather
than a flat placeholder: at least ART_EDGE_SHARE of its pixels sit on an edge), every given key required, with
"retry": n. After the step's wait the device screen is OCRed up to "polls" times (EXPECT_POLLS by default), and
for "art" each poll may still be waiting for a download; if the expectation is unmet,
the step's action runs again, up to n times. run.json records each such step's "expect_met" (null when
no screenshot could be read, which never retries) and "attempts"; a step whose expectation stayed unmet
is marked "unreached". With "required": true in the expectation, a missing or unreadable match
ends the tour as broken before the next action.

A scenario may list "error_words": text the app shows only when its server broke the tour, such as an
error dialog. They are looked for in every expect check's OCR and in one more screenshot after the last
step. A run with an unreached step or an error word is broken, not the SDK's doing: run.json records
"broken" with the reason, and run.py exits 3 after collecting the media, so batch.py tours it again.

Outputs in runs/<run-id>/: logs.jsonl and requests.jsonl (from the receiver), run.json (steps with
host times), perf.jsonl, revyl/timeline.json and recording.mp4.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def revyl(*args, timeout=180):
    result = subprocess.run(["revyl", *args], capture_output=True, text=True, timeout=timeout)
    if result.returncode != 0:
        raise RuntimeError(f"revyl {' '.join(args[:3])} failed: {result.stderr.strip()[-400:]}")
    return result.stdout


def tap_button(sid, spec):
    with tempfile.TemporaryDirectory() as directory:
        path = os.path.join(directory, "hierarchy.json")
        revyl("device", "hierarchy", "--session-id", sid, "--out", path, "--json")
        with open(path) as source:
            roots = json.load(source)

    def descendants(nodes):
        for node in nodes:
            yield node
            yield from descendants(node.get("children", []))

    nodes = list(descendants(roots))
    if "title" in spec and not any(n.get("AXLabel") == spec["title"] and n.get("type") == "StaticText" for n in nodes):
        return False
    matches = [n for n in nodes if n.get("type") == "Button" and n.get("enabled") is True
               and n.get("AXLabel") == spec["label"] and ("id" not in spec or n.get("AXUniqueId") == spec["id"])]
    if len(matches) != 1:
        raise RuntimeError(f"expected one enabled {spec['label']} button, found {len(matches)}")
    frame = matches[0]["frame"]
    x = round(frame["x"] + frame["width"] / 2)
    y = round(frame["y"] + frame["height"] / 2)
    revyl("device", "tap", "--session-id", sid, "--x", str(x), "--y", str(y), "--json")
    return True


def now_ms():
    return int(time.time() * 1000)


EXPECT_POLLS = 3
EXPECT_POLL_S = 0.7


def screen_text(sid, path):
    """The device screen's OCR text, or None when the screenshot or OCR fails."""
    try:
        revyl("device", "screenshot", "--session-id", sid, "--out", path, "--json")
        return subprocess.run(["tesseract", path, "stdout", "--psm", "11"], capture_output=True, text=True, timeout=90).stdout
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        print(f"expect check failed: {error}", file=sys.stderr)
        return None


def error_words_in(text, error_words):
    lowered = " ".join(text.split()).lower()
    return [word for word in error_words if word.lower() in lowered]


ART_EDGE_SHARE = 0.05
ART_INSET_PT = 10


def art_loaded(path, box, points_wide):
    """Whether the screenshot's box, in points, holds artwork: on Amperfy's album grid and player, a placeholder cell
    has 0-3 % of its pixels on an edge and the plainest loaded cover 7 %."""
    import numpy as np
    from PIL import Image
    image = Image.open(path).convert("L")
    scale = image.width / points_wide
    x, y, w, h = box
    crop = np.asarray(image.crop(tuple(int(v * scale) for v in (x + ART_INSET_PT, y + ART_INSET_PT, x + w - ART_INSET_PT, y + h - ART_INSET_PT))), dtype=float)
    gradient = np.abs(np.diff(crop, axis=1))[:-1, :] + np.abs(np.diff(crop, axis=0))[:, :-1]
    return float((gradient > 24).mean()) >= ART_EDGE_SHARE


def expectation_met(expect, text, screens, path=None, points_wide=None):
    lowered = " ".join(text.split()).lower()
    if "words" in expect and not any(word.lower() in lowered for word in expect["words"]):
        return False
    if "regex" in expect and not re.search(expect["regex"], " ".join(text.split())):
        return False
    if "art" in expect and not all(art_loaded(path, box, points_wide) for box in expect["art"]):
        return False
    if "screen" in expect:
        sys.path.insert(0, os.path.join(HERE, "..", "eval"))
        import fidelity
        return fidelity.classify_screen(fidelity.tokens(text), screens)[0] == expect["screen"]
    return True


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--build-version-id", required=True)
    p.add_argument("--endpoint", required=True, help="public URL of the OTLP receiver")
    p.add_argument("--arm", choices=["replay", "off", "private", "default"], default="replay",
                   help="default sets no masking, image or touch setting, so the app runs with the SDK's privacy defaults")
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
    if a.arm == "default":
        a.masking, a.images = "default", "default"

    run_dir = os.path.abspath(os.path.join(a.out, a.run_id))
    os.makedirs(run_dir, exist_ok=True)
    scenario = json.load(open(a.scenario))
    screens = (json.load(open(os.path.join(os.path.dirname(a.scenario), scenario["screens"])))["screens"]
               if "screens" in scenario else None)
    error_words = scenario.get("error_words", [])
    errors_seen = []

    privacy = [] if a.arm == "default" else [
        f"SESSION_REPLAY_TEXT_MASKING={a.masking}", f"SESSION_REPLAY_IMAGES={a.images}",
        # Touches are off by default; the eval turns them on because it aligns on touch-down times.
        "SESSION_REPLAY_TOUCHES=on"]
    env = [f"OTEL_EXPORTER_OTLP_ENDPOINT={a.endpoint.rstrip('/')}/r/{a.run_id}", f"SESSION_REPLAY={'off' if a.arm == 'off' else 'on'}",
           *privacy, *scenario.get("launch_env", []), *a.launch_env]
    start_args = ["device", "start", "--platform", "ios", "--build-version-id", a.build_version_id, "--open=false",
                  "--computer=none", "--json", "--timeout", "900", "--intent", "session replay eval run"]
    if a.device_model:
        start_args += ["--device-model", a.device_model]
    for e in env:
        start_args += ["--launch-env", e]
    prepared = [subprocess.run(cmd, cwd=os.path.dirname(os.path.abspath(a.scenario)), capture_output=True, text=True,
                               timeout=120, check=True).stdout.strip() for cmd in scenario.get("prepare", [])]
    requested = now_ms()
    session = json.loads(revyl(*start_args, timeout=600))
    sid = session["session_id"]
    record = {"run_id": a.run_id, "arm": a.label or a.arm, "replay_arm": a.arm, "launch_env": a.launch_env, "session_id": sid, "build_version_id": a.build_version_id,
              "device_model": session.get("device_model"), "os_version": session.get("os_version"),
              "viewport_points": [session.get("screen_width"), session.get("screen_height")],
              "start_requested_epoch_ms": requested, "device_ready_epoch_ms": now_ms(), "started_at": session.get("started_at"),
              "masking": a.masking, "images": a.images, "scenario": scenario["name"], "video_start_epoch_ms": None, "steps": []}
    if prepared:
        record["prepared"] = prepared
    perf_file = open(os.path.join(run_dir, "perf.jsonl"), "w")
    perf = subprocess.Popen(["revyl", "device", "perf", "--session-id", sid, "--interval", "1s", "--json"],
                            stdout=perf_file, stderr=subprocess.DEVNULL)
    try:
        def act(step):
            action = step["action"]
            if action == "tap" and "label" in step:
                tap_button(sid, step)
            elif action == "tap":
                revyl("device", "tap", "--session-id", sid, "--x", str(step["x"]), "--y", str(step["y"]), "--json")
            elif action == "swipe":
                revyl("device", "swipe", "--session-id", sid, "--x", str(step["x"]), "--y", str(step["y"]),
                      "--direction", step["direction"], "--duration", str(step.get("duration", 400)), "--json")
            elif action == "type":
                revyl("device", "type", "--session-id", sid, "--x", str(step["x"]), "--y", str(step["y"]),
                      "--text", step["text"], "--json")
            elif action != "wait":
                raise ValueError(action)

        def landed(expect):
            """True or False from the screen, or None when no check could read it, which never retries."""
            seen = False
            polls = expect.get("polls", EXPECT_POLLS)
            for poll in range(polls):
                text = screen_text(sid, os.path.join(run_dir, "expect.png"))
                if text is not None:
                    seen = True
                    errors_seen.extend(w for w in error_words_in(text, error_words) if w not in errors_seen)
                    if expectation_met(expect, text, screens, os.path.join(run_dir, "expect.png"), record["viewport_points"][0] or 440):
                        return True
                if poll + 1 < polls:
                    time.sleep(EXPECT_POLL_S)
            return False if seen else None

        for step in scenario["steps"]:
            t0 = now_ms()
            act(step)
            t1 = now_ms()
            entry = {"t_epoch_ms": t0, "done_epoch_ms": t1, "action": step["action"], "name": step["name"],
                     "screen_label": step["screen"]}
            record["steps"].append(entry)
            time.sleep(step.get("wait", 2))
            if "dismiss" in step:
                entry["dismissed"] = tap_button(sid, step["dismiss"])
            expect = step.get("expect")
            if expect:
                entry["attempts"] = 1
                entry["expect_met"] = landed(expect)
                while entry["expect_met"] is False and entry["attempts"] <= expect.get("retry", 0):
                    entry["attempts"] += 1
                    entry.setdefault("retry_epoch_ms", []).append(now_ms())
                    act(step)
                    time.sleep(step.get("wait", 2))
                    entry["expect_met"] = landed(expect)
                if expect.get("required") and not entry["expect_met"]:
                    entry["unreached"] = True
                    break
                if entry["expect_met"] is False:
                    entry["unreached"] = True
        if error_words:
            text = screen_text(sid, os.path.join(run_dir, "expect.png"))
            errors_seen.extend(w for w in error_words_in(text or "", error_words) if w not in errors_seen)
        time.sleep(scenario.get("flush_wait", 8))
        record["end_epoch_ms"] = now_ms()
        unreached = [s["name"] for s in record["steps"] if s.get("unreached")]
        if unreached or errors_seen:
            record["broken"] = {"unreached": unreached, "error_words": errors_seen}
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
        if os.path.exists(os.path.join(run_dir, "expect.png")):
            os.remove(os.path.join(run_dir, "expect.png"))
        open(os.path.join(run_dir, "logs.jsonl"), "a").close()

    out = os.path.join(run_dir, "revyl")
    revyl("session", "download", sid, "--no-clips", "--include-full-video", "--output-directory", out, "--json", timeout=1900)
    video = os.path.join(out, "video.mp4")
    if os.path.exists(video):
        shutil.copy(video, os.path.join(run_dir, "recording.mp4"))
    print(json.dumps({"run_id": a.run_id, "session_id": sid, "dir": run_dir, "broken": record.get("broken")}))
    if record.get("broken"):
        sys.exit(3)


if __name__ == "__main__":
    main()
