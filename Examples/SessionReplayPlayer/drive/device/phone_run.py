#!/usr/bin/env python3
"""drive/run.py's tour on a USB-attached physical iPhone: devicectl installs and launches, WebDriverAgent drives,
recorder (AVFoundation over USB) records, Apple Vision OCRs the expect checks. Writes the same run dir layout
(run.json, perf.jsonl, recording.mp4, revyl/timeline.json) so score_run.py and run_eval.py --rescore read it."""
import argparse, base64, json, os, re, signal, subprocess, sys, time, urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
EVAL = os.environ.get("EVAL_DIR")
SRC_W, SRC_H = 440.0, 956.0
BACK_BUTTON = (40, 84)
EXPECT_POLLS, EXPECT_POLL_S = 3, 0.7


def now_ms():
    return int(time.time() * 1000)


def sh(*cmd, timeout=180, check=True):
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    if check and r.returncode != 0:
        raise RuntimeError(f"{' '.join(cmd[:4])} failed: {r.stderr.strip()[-600:]}")
    return r


class WDA:
    def __init__(self, base):
        self.base = base.rstrip("/")
        self.sid = self.req("POST", "/session", {"capabilities": {"alwaysMatch": {}}})["sessionId"]
        size = self.req("GET", f"/session/{self.sid}/window/size")["value"]
        self.w, self.h = float(size["width"]), float(size["height"])

    def req(self, method, path, body=None, timeout=60):
        data = json.dumps(body).encode() if body is not None else None
        rq = urllib.request.Request(self.base + path, data=data, method=method, headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(rq, timeout=timeout) as resp:
            return json.loads(resp.read())

    def pt(self, x, y, anchor="scale"):
        """Scenario points (iPhone 18 Pro Max, 440x956) to this phone: top and bottom bands keep their distance to
        their edge (status, navigation and tab bars), the rest scales. anchor="top" or "bottom" keeps the distance
        to that edge, for rows of a list scrolled to its top or its end, whose heights are fixed in points."""
        nx = x * self.w / SRC_W
        if (y <= 160 and anchor != "bottom") or anchor == "top":
            ny = y
        elif y >= SRC_H - 160 or anchor == "bottom":
            ny = self.h - (SRC_H - y)
        else:
            ny = 160 + (y - 160) * (self.h - 320) / (SRC_H - 320)
        return round(nx), round(ny)

    def actions(self, seq):
        self.req("POST", f"/session/{self.sid}/actions", {"actions": [{"type": "pointer", "id": "finger1",
                 "parameters": {"pointerType": "touch"}, "actions": seq}]})

    def tap(self, x, y, anchor="scale"):
        x, y = self.pt(x, y, anchor)
        self.actions([{"type": "pointerMove", "duration": 0, "x": x, "y": y}, {"type": "pointerDown", "button": 0},
                      {"type": "pause", "duration": 60}, {"type": "pointerUp", "button": 0}])

    def swipe(self, x, y, direction, duration, anchor="scale"):
        x, y = self.pt(x, y, anchor)
        h = SRC_H if anchor != "scale" else self.h
        dx, dy = {"up": (0, -0.5 * h), "down": (0, 0.5 * h), "left": (-0.5 * self.w, 0), "right": (0.5 * self.w, 0)}[direction]
        ex, ey = max(1, min(self.w - 1, x + dx)), max(1, min(self.h - 1, y + dy))
        if direction == "right" and x <= 4:
            self.tap(*BACK_BUTTON)
            return
        self.actions([{"type": "pointerMove", "duration": 0, "x": x, "y": y}, {"type": "pointerDown", "button": 0},
                      {"type": "pointerMove", "duration": int(duration), "x": round(ex), "y": round(ey)}, {"type": "pointerUp", "button": 0}])

    def type(self, x, y, text):
        self.tap(x, y)
        time.sleep(0.8)
        self.req("POST", f"/session/{self.sid}/wda/keys", {"value": list(text)})

    def screenshot(self, path):
        png = base64.b64decode(self.req("GET", "/screenshot")["value"])
        open(path, "wb").write(png)

    def close(self):
        try:
            self.req("DELETE", f"/session/{self.sid}")
        except Exception:
            pass


def screen_text(wda, path):
    try:
        wda.screenshot(path)
        return sh(os.path.join(HERE, "ocr"), path, timeout=60).stdout
    except Exception as error:
        print(f"expect check failed: {error}", file=sys.stderr)
        return None


def expectation_met(expect, text, screens):
    lowered = " ".join(text.split()).lower()
    if "words" in expect and not any(word.lower() in lowered for word in expect["words"]):
        return False
    if "regex" in expect and not re.search(expect["regex"], " ".join(text.split())):
        return False
    if "screen" in expect:
        sys.path.insert(0, EVAL)
        import fidelity
        return fidelity.classify_screen(fidelity.tokens(text), screens)[0] == expect["screen"]
    return True


def launch_args(env):
    args = []
    for item in env:
        key, value = item.split("=", 1)
        args += [f"-{key}", value]
    return args


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--app", required=True, help=".app bundle to install")
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--udid", required=True, help="CoreDevice identifier for devicectl")
    p.add_argument("--hw-udid", required=True, help="hardware UDID for xctrace")
    p.add_argument("--wda", default="http://127.0.0.1:8100")
    p.add_argument("--mjpeg", default="http://127.0.0.1:9100")
    p.add_argument("--endpoint", required=True)
    p.add_argument("--arm", choices=["replay", "off"], default="replay")
    p.add_argument("--masking", default="none")
    p.add_argument("--images", default="content")
    p.add_argument("--run-id", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--scenario", required=True)
    p.add_argument("--device-label", default="iPhone 17")
    p.add_argument("--os-version", default="27.0")
    p.add_argument("--no-record", action="store_true", help="no MJPEG recording: a cost-only control")
    p.add_argument("--anchors", help="device-anchors.json: per app, the steps whose points keep their distance to the top or bottom edge")
    a = p.parse_args()

    run_dir = os.path.abspath(os.path.join(a.out, a.run_id))
    os.makedirs(os.path.join(run_dir, "revyl"), exist_ok=True)
    scenario = json.load(open(a.scenario))
    screens = (json.load(open(os.path.join(os.path.dirname(a.scenario), scenario["screens"])))["screens"] if "screens" in scenario else None)
    error_words, errors_seen = scenario.get("error_words", []), []
    anchors = json.load(open(a.anchors)).get(scenario["name"].split("-")[0], {}) if a.anchors else {}
    step_anchor = {name: anchor for anchor, names in anchors.items() for name in names}
    env = [f"OTEL_EXPORTER_OTLP_ENDPOINT={a.endpoint.rstrip('/')}/r/{a.run_id}", f"SESSION_REPLAY_TEXT_MASKING={a.masking}",
           f"SESSION_REPLAY_IMAGES={a.images}", f"SESSION_REPLAY={'off' if a.arm == 'off' else 'on'}", "SESSION_REPLAY_TOUCHES=on",
           *scenario.get("launch_env", [])]

    sh("xcrun", "devicectl", "device", "uninstall", "app", "--device", a.udid, a.bundle_id, check=False, timeout=120)
    sh("xcrun", "devicectl", "device", "install", "app", "--device", a.udid, a.app, timeout=600)
    wda = WDA(a.wda)
    wda.req("POST", "/wda/homescreen")
    rec_path = os.path.join(run_dir, "recording.mp4")
    if a.no_record:
        rec, first = None, {"first_frame_epoch_ms": now_ms(), "width": None, "height": None}
    else:
        wda.req("POST", f"/session/{wda.sid}/appium/settings", {"settings": {"mjpegServerFramerate": 30, "mjpegScalingFactor": 75, "mjpegServerScreenshotQuality": 75}})
        rec = subprocess.Popen([sys.executable, os.path.join(HERE, "mjpeg_rec.py"), a.mjpeg, rec_path], stdout=subprocess.PIPE,
                               stderr=open(os.path.join(run_dir, "recorder.log"), "w"), text=True)
        first = json.loads(rec.stdout.readline())
        first.update(width=round(wda.w * 3 * 0.75), height=round(wda.h * 3 * 0.75))
    perf = subprocess.Popen([sys.executable, os.path.join(HERE, "perf_sampler.py"), a.hw_udid, a.bundle_id, os.path.join(run_dir, "perf.jsonl")],
                            stderr=open(os.path.join(run_dir, "perf.log"), "w"))
    requested = now_ms()
    env_json = json.dumps(dict(e.split("=", 1) for e in env))
    sh("xcrun", "devicectl", "device", "process", "launch", "--device", a.udid, "--terminate-existing",
       "--environment-variables", env_json, a.bundle_id, "--", *launch_args(env), timeout=120)
    record = {"run_id": a.run_id, "arm": a.arm, "replay_arm": a.arm, "launch_env": [], "session_id": None, "build_version_id": os.path.basename(a.app),
              "device_model": a.device_label, "os_version": a.os_version, "viewport_points": [wda.w, wda.h], "real_device": True,
              "start_requested_epoch_ms": requested, "device_ready_epoch_ms": now_ms(), "started_at": None,
              "masking": a.masking, "images": a.images, "scenario": scenario["name"], "video_start_epoch_ms": first["first_frame_epoch_ms"],
              "video_px": [first["width"], first["height"]], "steps": []}
    actions = []
    time.sleep(3)
    try:
        def act(step):
            t = now_ms()
            anchor = step_anchor.get(step["name"], "scale")
            if step["action"] == "tap":
                wda.tap(step["x"], step["y"], anchor)
            elif step["action"] == "swipe":
                wda.swipe(step["x"], step["y"], step["direction"], step.get("duration", 400), anchor)
            elif step["action"] == "type":
                wda.type(step["x"], step["y"], step["text"])
            elif step["action"] != "wait":
                raise ValueError(step["action"])
            if step["action"] != "wait":
                actions.append({"type": step["action"], "video_timestamp_start": (t - first["first_frame_epoch_ms"]) / 1000.0,
                                "video_timestamp_end": (now_ms() - first["first_frame_epoch_ms"]) / 1000.0, "name": step["name"]})

        def landed(expect):
            seen = False
            for poll in range(EXPECT_POLLS):
                text = screen_text(wda, os.path.join(run_dir, "expect.png"))
                if text is not None:
                    seen = True
                    errors_seen.extend(w for w in error_words if w.lower() in " ".join(text.split()).lower() and w not in errors_seen)
                    if expectation_met(expect, text, screens):
                        return True
                if poll + 1 < EXPECT_POLLS:
                    time.sleep(EXPECT_POLL_S)
            return False if seen else None

        for step in scenario["steps"]:
            t0 = now_ms()
            act(step)
            entry = {"t_epoch_ms": t0, "done_epoch_ms": now_ms(), "action": step["action"], "name": step["name"], "screen_label": step["screen"]}
            record["steps"].append(entry)
            time.sleep(step.get("wait", 2))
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
                if entry["expect_met"] is False:
                    entry["unreached"] = True
        if error_words:
            text = screen_text(wda, os.path.join(run_dir, "expect.png")) or ""
            errors_seen.extend(w for w in error_words if w.lower() in " ".join(text.split()).lower() and w not in errors_seen)
        time.sleep(scenario.get("flush_wait", 8))
        record["end_epoch_ms"] = now_ms()
        unreached = [s["name"] for s in record["steps"] if s.get("unreached")]
        if unreached or errors_seen:
            record["broken"] = {"unreached": unreached, "error_words": errors_seen}
    finally:
        perf.send_signal(signal.SIGINT)
        try:
            perf.wait(timeout=60)
        except subprocess.TimeoutExpired:
            perf.kill()
        sh("xcrun", "devicectl", "device", "process", "terminate", "--device", a.udid, "--pid",
           str(perf_pid(a.udid, a.bundle_id) or 0), check=False, timeout=60)
        if rec:
            rec.send_signal(signal.SIGINT)
            rec.wait(timeout=300)
        wda.close()
        crashes = sh("xcrun", "devicectl", "device", "info", "files", "--device", a.udid, "--domain-type", "systemCrashLogs",
                     check=False, timeout=60).stdout
        record["crash_logs_matching"] = [l.strip() for l in crashes.splitlines() if a.bundle_id.split(".")[-1].lower() in l.lower()
                                         or os.path.basename(a.app).split(".")[0].lower() in l.lower()]
        proc_name = sh("/usr/libexec/PlistBuddy", "-c", "Print :CFBundleExecutable", os.path.join(a.app, "Info.plist")).stdout.strip()
        record["perf_export"] = sh(sys.executable, os.path.join(HERE, "perf_export.py"), run_dir, proc_name, check=False, timeout=300).stdout.strip()
        json.dump(record, open(os.path.join(run_dir, "run.json"), "w"), indent=1)
        json.dump({"actions": actions}, open(os.path.join(run_dir, "revyl", "timeline.json"), "w"), indent=1)
        if os.path.exists(os.path.join(run_dir, "expect.png")):
            os.remove(os.path.join(run_dir, "expect.png"))
        open(os.path.join(run_dir, "logs.jsonl"), "a").close()
    print(json.dumps({"run_id": a.run_id, "dir": run_dir, "broken": record.get("broken")}))
    if record.get("broken"):
        sys.exit(3)


def perf_pid(udid, bundle_id):
    r = sh("xcrun", "devicectl", "device", "info", "processes", "--device", udid, "--json-output", "/dev/stdout", check=False, timeout=60)
    try:
        body = r.stdout[r.stdout.index("{"):]
        procs = json.loads(body[:body.rindex("}") + 1])["result"]["runningProcesses"]
    except Exception:
        return None
    for proc in procs:
        if bundle_id in (proc.get("executable") or "") or proc.get("bundleIdentifier") == bundle_id:
            return proc.get("processIdentifier")
    return None


if __name__ == "__main__":
    main()
