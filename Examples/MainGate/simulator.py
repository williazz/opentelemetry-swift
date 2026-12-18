import argparse
import json
import os
import plistlib
import shutil
import subprocess
import tempfile
import time
import uuid
from pathlib import Path

SOURCE = Path("out/Build/Products/Release-iphonesimulator/MainGate.app")
ID = "io.opentelemetry.maingate"
FILE = "opentelemetry-configuration"
PREFIX = "OTEL_INSTRUMENTATION_"
SECTIONS = {
    "app_hang",
    "app_launch",
    "sessions",
    "session_replay",
    "screen",
    "signpost",
    "url_session",
    "users",
    "vitals",
    "core_ml",
    "core_data",
    "audio_session",
    "metric_kit",
    "network",
    "interaction",
    "crash",
}
YAML = """file_format: "1.0"
resource:
  attributes:
    - name: service.name
      value: yaml-${LAYER}
instrumentation/development:
  swift:
    common:
      default_enabled: false
    sessions:
      enabled: true
    session_replay:
      enabled: true
      text_masking: inputs
"""


def document(name):
    return {
        "file_format": "1.0",
        "resource": {"attributes": [{"name": "service.name", "value": name}]},
        "instrumentation/development": {
            "swift": {
                "common": {"default_enabled": False},
                "sessions": {"enabled": True},
                "session_replay": {"enabled": True},
            }
        },
    }


def fixture(app, case):
    plist = app / "Info.plist"
    info = plistlib.loads(plist.read_bytes())
    info.update(
        OpenTelemetryAutoStart=False,
        OpenTelemetryEnvironment={
            "LAYER": "plist",
            "OTEL_SERVICE_NAME": "plist-env",
            PREFIX + "COMMON_DEFAULT_ENABLED": "false",
            PREFIX + "SESSIONS_ENABLED": "true",
            PREFIX + "SESSION_REPLAY_ENABLED": "true",
            PREFIX + "SESSION_REPLAY_TEXT_MASKING": "none",
            "OTEL_METRICS_EXPORTER": "none",
            "OTEL_TRACES_EXPORTER": "none",
            "OTEL_LOGS_EXPORTER": "none",
        },
    )
    env = {}
    args = []
    if not case.startswith("env"):
        info["OpenTelemetry"] = document("plist")
        env["OTEL_SERVICE_NAME"] = "ignored"
    if case in ("yaml", "json", "explicit", "kill"):
        (app / (FILE + ".yaml")).write_text(YAML)
    if case in ("json", "explicit"):
        (app / (FILE + ".json")).write_text(json.dumps(document("json")))
    if case == "explicit":
        env.update(OTEL_CONFIG_FILE=FILE + ".yaml", LAYER="process")
        args = ["-LAYER", "argument"]
    if case == "kill":
        env["OTEL_SDK_DISABLED"] = "true"
    if case in ("env-arg", "env-process"):
        args = ["-OTEL_SERVICE_NAME", "argument", "-" + PREFIX + "SESSION_REPLAY_TEXT_MASKING", "inputs"]
    if case == "env-process":
        env.update(OTEL_SERVICE_NAME="process")
        env[PREFIX + "SESSION_REPLAY_TEXT_MASKING"] = "all"
    plist.write_bytes(plistlib.dumps(info))
    return env, args


CASES = {
    "explicit": ("yaml-process", "inputs"),
    "json": ("json", "all"),
    "yaml": ("yaml-plist", "inputs"),
    "plist": ("plist", "all"),
    "env": ("plist-env", "none"),
    "env-arg": ("argument", "inputs"),
    "env-process": ("process", "all"),
    "kill": ("yaml-plist", "inputs"),
}


def expected(case):
    service, text = CASES[case]
    on = case != "kill"
    installed = {"sessions", "session_replay"} if on else set()
    return {
        **{k: "installed" if k in installed else "disabled" for k in SECTIONS},
        "service": service,
        "text": text,
        "images": "placeholder",
        "LabelCanary": str(on and text != "all").lower(),
        "FieldCanary": str(on and text == "none").lower(),
        "SecureCanary": "false",
        '"m":': str(on).lower(),
        "replayed": str(on).lower(),
    }


def run(sim, n):
    def ctl(*args, env=None):
        return subprocess.check_output(["xcrun", "simctl", *args], text=True, timeout=45, env=env).strip()

    failed = 0
    for case in CASES:
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp) / SOURCE.name
            shutil.copytree(SOURCE, app)
            child, args = fixture(app, case)
            env = dict(os.environ, **{"SIMCTL_CHILD_" + k: v for k, v in child.items()})
            ctl("install", sim, app)
            docs = Path(ctl("get_app_container", sim, ID, "data")) / "Documents"
            for i in range(n):
                key = uuid.uuid4().hex
                path = docs / (key + ".json")
                ctl("launch", "--terminate-running-process", sim, ID, "-Probe", key, *args, env=env)
                deadline = time.monotonic() + 12
                while not path.exists() and time.monotonic() < deadline:
                    time.sleep(0.1)
                got = json.loads(path.read_text()) if path.exists() else {"invalid": "no receipt"}
                want = expected(case)
                diff = {
                    k: [want.get(k), got.get(k)] for k in want.keys() | got.keys() if want.get(k) != got.get(k)
                }
                failed += bool(diff)
                print(json.dumps({"case": case, "run": i + 1, "diff": diff}), flush=True)
            ctl("terminate", sim, ID)
    return failed


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("sim")
    parser.add_argument("--pilot", action="store_true")
    p = parser.parse_args()
    raise SystemExit(bool(run(p.sim, 1 if p.pilot else 10)))
