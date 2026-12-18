#!/usr/bin/env python3
"""Unattended session replay eval: build every app in the set against one SDK ref, tour each n times on
Revyl, score the runs, and compare them with a stored baseline.

    eval/ci/run_eval.py --sdk-ref dev/session-replay --out ~/eval-runs/2026-12-08 \
        [--apps all|wikipedia,vlc] [--n 3] [--baseline eval/ci/baseline.json] [--write-baseline FILE]
        [--sessions 2] [--score-workers 3] [--no-trace] [--fail-on-regression]

Each phase records what it finished in <out>/state.json, so rerunning the same command resumes.
See eval/ci/README.md for prerequisites, metrics and the comparison rule.
"""
from __future__ import annotations

import argparse
import concurrent.futures as cf
import contextlib
import csv
import datetime
import hashlib
import json
import os
import random
import re
import shutil
import socket
import statistics
import subprocess
import sys
import threading
import time
import uuid
from pathlib import Path
from typing import Any, Callable

CI_DIR: Path = Path(__file__).resolve().parent
EVAL_DIR: Path = CI_DIR.parent
PLAYER_DIR: Path = EVAL_DIR.parent
APPS_DIR: Path = EVAL_DIR / "apps"
FORK_URL: str = "https://github.com/williazz/opentelemetry-swift"
PROJECT_ID: str = "00000000-0000-4000-8000-000000000001"
BUILD_BRANCH: str = "replay-eval-ci"

# metric: (direction, threshold). direction -1 = lower is better, +1 = higher is better. A change
# counts only when the median moves by more than the threshold in the worse (or better) direction
# AND leaves the baseline's run range [min, max]: with n = 3 the range is the noise we have.
METRICS: dict[str, tuple[int, float]] = {
    "replay_coverage": (+1, 0.05),
    "pixel_diff_motion": (-1, 0.01),
    "pixel_diff_still": (-1, 0.01),
    "pixel_diff_nontext_motion": (-1, 0.01),
    "pixel_diff_nontext_still": (-1, 0.01),
    "text_recall": (+1, 0.05),
    "screen_agreement": (+1, 0.05),
    "sdk_holes": (-1, 0.5),
    "sdk_gap_ms_max": (-1, 200.0),
    "drift_p95_ms": (-1, 10.0),
    "event_offset_p50_ms": (-1, 100.0),
    "event_offset_p95_ms": (-1, 250.0),
    "recovery_max_ms": (-1, 100.0),
}

# Time-sync bars. Drift and recovery are the player's own (eval/README.md). The event-offset bar for
# real apps includes SDK capture latency: README "Event offset on real apps".
BARS: dict[str, float] = {"drift_p95_ms": 33.4, "recovery_max_ms": 250.0, "event_offset_p50_ms": 250.0,
                          "event_offset_p95_ms": 1000.0}

# Apps whose content changes between tours (live feeds): their changes are reported, never gated, since an
# A/A pair of the same SDK on different nights moves them past their thresholds (CREW.md's A/A rule).
REPORTED_ONLY: dict[str, str] = {"mlem": "live feed", "voyager": "live feed"}

LOCK = threading.Lock()


def log(message: str) -> None:
    with LOCK:
        print(time.strftime("%H:%M:%S"), message, flush=True)


def run(cmd: list[str], *, cwd: Path | None = None, timeout: float = 3600, env: dict[str, str] | None = None,
        check: bool = True) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout,
                          env={**os.environ, "OTEL_METRICS_EXPORTER": "none", **(env or {})})
    if check and proc.returncode != 0:
        raise RuntimeError(f"{' '.join(cmd[:4])} exited {proc.returncode}: {(proc.stderr or proc.stdout).strip()[-800:]}")
    return proc


class State:
    def __init__(self, path: Path) -> None:
        self.path = path
        self.data: dict[str, Any] = json.loads(path.read_text()) if path.exists() else {}

    def get(self, *keys: str) -> Any:
        node: Any = self.data
        for key in keys:
            node = node.get(key) if isinstance(node, dict) else None
        return node

    def set(self, value: Any, *keys: str) -> None:
        with LOCK:
            node = self.data
            for key in keys[:-1]:
                node = node.setdefault(key, {})
            node[keys[-1]] = value
            self.path.write_text(json.dumps(self.data, indent=1))


class RefError(RuntimeError):
    pass


def remote_refs(pattern: str) -> dict[str, str]:
    """Every ref on the fork that `git ls-remote` matches with `pattern`, by full name. ls-remote matches a pattern
    against the tail of each ref, so `refs/heads/dev/x` also matches `refs/heads/dev/ci/refs/heads/dev/x` and
    `dev/x` matches `refs/heads/dev/ci/dev/x`: look a ref up by its full name in the result, never by position."""
    refs: dict[str, str] = {}
    for line in run(["git", "ls-remote", FORK_URL, pattern]).stdout.splitlines():
        sha, name = line.split("\t")
        refs[name] = sha
    return refs


def remote_head(branch: str) -> str | None:
    return remote_refs(f"refs/heads/{branch}").get(f"refs/heads/{branch}")


def resolve_sdk(ref: str) -> tuple[str, str]:
    """The fork's commit for --sdk-ref, with the full ref name it came from: a 40-hex commit as is, otherwise exactly
    `refs/heads/<ref>`, else exactly the tag `refs/tags/<ref>` (peeled), else `<ref>` itself when it is a full name."""
    if re.fullmatch(r"[0-9a-f]{40}", ref):
        return ref, ref
    refs = remote_refs(ref)
    for name in (f"refs/heads/{ref}", f"refs/tags/{ref}^{{}}", f"refs/tags/{ref}", ref):
        if name in refs:
            return refs[name], name.removesuffix("^{}")
    near = ", ".join(sorted(refs)) or "none"
    raise RefError(f"--sdk-ref {ref} is not a branch, tag or ref on {FORK_URL} (refs ending in it: {near})")


def run_prefix(slug: str) -> str:
    """An app's run-id prefix: the first three letters of its first word and the initial of each later word, as in
    swi for swiftfin and swia for swiftfin-avplayer."""
    first, *rest = slug.split("-")
    return first[:3] + "".join(word[0] for word in rest)


def discover_apps(selection: str) -> list[str]:
    ready = sorted(d.name for d in APPS_DIR.iterdir()
                   if all((d / f).exists() for f in ("apply.sh", "revyl.yaml", f"scenario-{d.name}.json", f"screens-{d.name}.json")))
    shared = [prefix for prefix in {run_prefix(slug) for slug in ready} if sum(run_prefix(slug) == prefix for slug in ready) > 1]
    if shared:
        raise SystemExit(f"apps share a run-id prefix, so their run ids and receiver directories would mix: {sorted(shared)}")
    if selection == "all":
        return ready
    chosen = [a.strip() for a in selection.split(",") if a.strip()]
    missing = [a for a in chosen if a not in ready]
    if missing:
        raise SystemExit(f"not runnable (need apply.sh, revyl.yaml, scenario and screens): {missing}")
    return chosen


def revyl_json(*args: str, timeout: float = 600) -> Any:
    return json.loads(run(["revyl", *args, "--json"], timeout=timeout).stdout)


def find_key(node: Any, key: str) -> Any:
    if isinstance(node, dict):
        if node.get(key):
            return node[key]
        node = list(node.values())
    if isinstance(node, list):
        for child in node:
            found = find_key(child, key)
            if found:
                return found
    return None


def revyl_app_id(slug: str) -> str:
    name = f"otel-replay-{slug}"
    listing = revyl_json("app", "list", "--platform", "ios", "--search", name)
    apps = listing if isinstance(listing, list) else listing.get("apps") or []
    for app in apps:
        if app.get("name") == name:
            return app["id"]
    return find_key(revyl_json("app", "create", "--name", name, "--platform", "ios"), "id")


def write_revyl_config(source: Path, checkout: Path, app_id: str) -> None:
    text = (source / "revyl.yaml").read_text()
    text = re.sub(r"(app_id:\s*)<[^>]+>", rf"\g<1>{app_id}", text)
    text = re.sub(r"(id:\s*)<revyl-project-id>", rf"\g<1>{PROJECT_ID}", text)
    if not re.search(r"^project:", text, re.M):
        text = f"project:\n  id: {PROJECT_ID}\n" + text
    (checkout / ".revyl").mkdir(exist_ok=True)
    (checkout / ".revyl" / "config.yaml").write_text(text)


TRACED_BRANCH_PREFIX: str = "dev/session-replay-eval-traced-"


class TraceError(RuntimeError):
    pass


def push_token() -> str | None:
    return os.environ.get("GH_TOKEN") or os.environ.get("WILLIAZZ_GITHUB_TOKEN")


def push_to_fork(repo: Path, refspec: str, *options: str) -> None:
    run(["git", "-C", str(repo), "-c", "credential.helper=",
         "-c", "credential.helper=!f() { echo username=x-access-token; echo \"password=$EVAL_PUSH_TOKEN\"; }; f",
         "push", "-q", *options, FORK_URL.replace("https://", "https://x-access-token@") + ".git", refspec],
        env={"EVAL_PUSH_TOKEN": push_token() or ""})


def promote(promotions: dict[str, str], work: Path) -> dict[str, str]:
    """Moves each `<source>-evaluated` branch forward to the commit of <source> this run evaluated, never backward:
    the fork's sync builds main's replay and viewer items from these branches, so only evaluated commits reach main.
    Returns what happened to each branch."""
    repo = work / "promote"
    if not (repo / ".git").exists():
        run(["git", "init", "-q", str(repo)])
        run(["git", "-C", str(repo), "remote", "add", "origin", FORK_URL])
    found = {source: remote_head(f"{source}-evaluated") for source in promotions}
    if missing := [f"refs/heads/{source}-evaluated" for source, head in found.items() if not head]:
        raise RuntimeError(f"{', '.join(missing)} not on {FORK_URL}: seed it by hand before promoting")
    heads: dict[str, str] = {source: head for source, head in found.items() if head}
    outcome: dict[str, str] = {}
    for source, sha in promotions.items():
        branch, current = f"{source}-evaluated", heads[source]
        if current == sha:
            outcome[branch] = f"already at {sha[:8]}"
            continue
        run(["git", "-C", str(repo), "fetch", "-q", "--filter=blob:none", "origin", f"refs/heads/{source}", sha,
             current])
        if run(["git", "-C", str(repo), "merge-base", "--is-ancestor", sha, "FETCH_HEAD"], check=False).returncode != 0:
            outcome[branch] = f"kept at {current[:8]}: {sha[:8]} is not on {source}"
            continue
        if run(["git", "-C", str(repo), "merge-base", "--is-ancestor", current, sha], check=False).returncode != 0:
            outcome[branch] = f"kept at {current[:8]}: {sha[:8]} does not contain it"
            continue
        push_to_fork(repo, f"{sha}:refs/heads/{branch}", f"--force-with-lease=refs/heads/{branch}:{current}")
        outcome[branch] = f"{current[:8]} -> {sha[:8]}"
    return outcome


def traced_sdk(sdk: str, work: Path) -> str:
    """The SDK commit with eval/ci/trace/inject.py applied, published as dev/session-replay-eval-traced-<sha12> on the
    fork (where every app's Swift package pin fetches from), or `sdk` itself if it already carries the trace."""
    branch = f"{TRACED_BRANCH_PREFIX}{sdk[:12]}"
    repo = work / "sdk-traced"

    def published() -> str | None:
        head = remote_head(branch)
        if not head:
            return None
        run(["git", "-C", str(repo), "fetch", "-q", "--depth", "2", "origin", head])
        if run(["git", "-C", str(repo), "rev-parse", f"{head}^"]).stdout.strip() != sdk:
            raise TraceError(f"{branch} on the fork is not a child of {sdk}")
        return head

    if not (repo / ".git").exists():
        run(["git", "init", "-q", str(repo)])
        run(["git", "-C", str(repo), "remote", "add", "origin", FORK_URL])
    run(["git", "-C", str(repo), "fetch", "-q", "--depth", "1", "origin", sdk])
    if existing := published():
        return existing
    run(["git", "-C", str(repo), "checkout", "-q", "--force", "--detach", sdk])
    run(["git", "-C", str(repo), "clean", "-q", "-fdx"])
    if (repo / "Sources/Instrumentation/SessionReplay/Core/ReplayTrace.swift").exists():
        return sdk
    injected = run([sys.executable, str(CI_DIR / "trace" / "inject.py"), str(repo)], check=False)
    if injected.returncode != 0:
        raise TraceError((injected.stderr or injected.stdout).strip())
    if not push_token():
        raise TraceError(f"{branch} is not on the fork and neither GH_TOKEN nor WILLIAZZ_GITHUB_TOKEN is set to push it")
    try:
        run(["git", "-C", str(repo), "add", "-A", "Sources"])
        run(["git", "-C", str(repo), "commit", "-q", "-m", "chore(sessionreplay): trace scheduler ticks for the app eval"])
        push_to_fork(repo, f"HEAD:refs/heads/{branch}")
    except RuntimeError as error:
        if existing := published():
            return existing
        raise TraceError(f"could not publish {branch}: {error}") from error
    return run(["git", "-C", str(repo), "rev-parse", "HEAD"]).stdout.strip()


def build_app(slug: str, sdk: str, work: Path, state: State, source: Path | None = None) -> str:
    """Builds `slug` from `source` (its eval/apps directory by default): apply.sh and revyl.yaml."""
    if state.get("builds", slug):
        return state.get("builds", slug)
    source = source or APPS_DIR / slug
    checkout = work / "apps" / slug
    run(["bash", str(source / "apply.sh"), str(checkout), sdk], timeout=3600)
    write_revyl_config(source, checkout, revyl_app_id(slug))
    last: Exception | None = None
    for attempt in range(2):
        try:
            result = json.loads(run(["revyl", "-C", str(checkout), "build", "--build-profile", "replay", "--platform", "ios",
                                     "--branch", BUILD_BRANCH, "--json"], timeout=5400).stdout)
            build_id = find_key(result, "build_version_id") or find_key(result, "version_id")
            if not build_id:
                raise RuntimeError(f"no build_version_id in revyl build output: {json.dumps(result)[:400]}")
            state.set(build_id, "builds", slug)
            log(f"built {slug}: {build_id}")
            return build_id
        except Exception as error:
            last = error
            log(f"build {slug} attempt {attempt + 1} failed: {error}")
    raise RuntimeError(f"build {slug} failed twice: {last}")


TUNNEL_REACHABLE_S: int = 1200


class Receiver:
    """otlp_receiver.py behind a cloudflared quick tunnel. A new quick-tunnel name can take minutes to resolve:
    on 2026-12-16 Cloudflare's own name servers answered NXDOMAIN for 5 to 15 min after the tunnel registered."""

    def __init__(self, out: Path) -> None:
        self.out = out
        sock = socket.socket()
        sock.bind(("127.0.0.1", 0))
        self.port = sock.getsockname()[1]
        sock.close()
        self.procs: list[subprocess.Popen[bytes]] = []
        self.url = ""

    def __enter__(self) -> "Receiver":
        self.out.mkdir(parents=True, exist_ok=True)
        env = {**os.environ, "OTEL_METRICS_EXPORTER": "none"}
        self.procs.append(subprocess.Popen([sys.executable, str(PLAYER_DIR / "otlp_receiver.py"), "--port", str(self.port),
                                            "--out", str(self.out)], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
        for attempt in range(8):
            tunnel_log = self.out / f"cloudflared-{attempt}.log"
            proc = subprocess.Popen(["cloudflared", "tunnel", "--no-autoupdate", "--url", f"http://127.0.0.1:{self.port}"],
                                    stdout=subprocess.DEVNULL, stderr=tunnel_log.open("w"))
            deadline = time.time() + 60
            while time.time() < deadline and proc.poll() is None:
                found = re.search(r"https://[a-z0-9-]+\.trycloudflare\.com", tunnel_log.read_text())
                if found:
                    self.url = found.group(0)
                    break
                time.sleep(1)
            if self.url:
                self.procs.append(proc)
                break
            proc.kill()
            time.sleep(20 * (attempt + 1))
        if not self.url:
            raise RuntimeError("no cloudflared quick tunnel after 8 attempts")
        deadline = time.time() + TUNNEL_REACHABLE_S
        while True:
            probe = subprocess.run(["curl", "-s", "-o", "/dev/null", "-w", "%{http_code}", f"{self.url}/"],
                                   capture_output=True, text=True)
            if probe.stdout.strip().startswith("2"):
                break
            if time.time() > deadline:
                raise RuntimeError(f"receiver not reachable through {self.url} after {TUNNEL_REACHABLE_S} s")
            time.sleep(3)
        log(f"receiver on :{self.port} via {self.url}")
        return self

    def __exit__(self, *_: Any) -> None:
        for proc in self.procs:
            proc.terminate()


TOUR_LEFT_APP_S: float = 10.0
REPLAY_ACTIVITY_EVENTS: tuple[str, ...] = ("session.replay.snapshot", "session.replay.mutation")


def replay_silence_s(run_dir: Path) -> float:
    """Seconds from the last scenario step's start to the last replay snapshot or mutation the run recorded. A tour
    whose app left the foreground keeps stepping while the replay records nothing: every usable tour of the
    2026-12-14 and 12-15 nightlies and the references stayed within 3.3 s, the broken bwauth tour reached 72 s."""
    steps = json.loads((run_dir / "run.json").read_text())["steps"]
    last_ms = 0.0
    with (run_dir / "logs.jsonl").open() as logs:
        for line in logs:
            for resource in json.loads(line).get("resourceLogs", []):
                for scope in resource.get("scopeLogs", []):
                    for record in scope.get("logRecords", []):
                        if record.get("eventName") in REPLAY_ACTIVITY_EVENTS:
                            last_ms = max(last_ms, int(record["timeUnixNano"]) / 1e6)
    return (steps[-1]["t_epoch_ms"] - last_ms) / 1000 if steps else 0.0


def collect_receiver_logs(receiver: Receiver, out: Path, run_id: str, offsets: dict[Path, int]) -> None:
    for name in ("logs.jsonl", "requests.jsonl"):
        source = receiver.out / run_id / name
        if source.exists():
            with source.open("rb") as received:
                received.seek(offsets.get(source, 0))
                (out / run_id / name).write_bytes(received.read())


def usable(run_dir: Path) -> bool:
    return (run_dir / "logs.jsonl").exists() and (run_dir / "logs.jsonl").stat().st_size > 0 and (run_dir / "recording.mp4").exists()


def tour_app(slug: str, build_id: str, n: int, max_sessions: int, receiver: Receiver, runs_root: Path, stamp: str,
             state: State) -> list[str]:
    """Tours an app n times. A tour that left the app (replay_silence_s over TOUR_LEFT_APP_S) is broken: it is
    toured once more in its arm under the run id with an "x" suffix and never scored."""
    if state.get("runs", slug):
        return state.get("runs", slug)
    out = runs_root / slug
    prefix = f"{run_prefix(slug)}{stamp}"
    seed = random.SystemRandom().randrange(1, 1 << 30)
    workers = json.loads((APPS_DIR / slug / "pin.json").read_text()).get("tour_workers", 3)
    cmd = [sys.executable, str(PLAYER_DIR / "drive" / "batch.py"), "--endpoint", receiver.url, "--out", str(out),
           "--scenario", str(APPS_DIR / slug / f"scenario-{slug}.json"),
           "--define", f"m={build_id},replay,SESSION_REPLAY_TRACE=on", "--cell", f"m={n}", "--seed", str(seed),
           "--workers", str(min(n, workers, max_sessions)), "--prefix", prefix]
    if (out / "schedule.json").exists():
        cmd.append("--resume")
    receiver_bytes_before_tour = {path: path.stat().st_size for path in receiver.out.glob("*/*.jsonl")}
    run(cmd, timeout=7200, check=False)
    ok = [json.loads(line)["run_id"] for line in (out / "batch.jsonl").read_text().splitlines() if json.loads(line)["exit"] == 0]
    for run_id in ok:
        collect_receiver_logs(receiver, out, run_id, receiver_bytes_before_tour)
    runs = sorted(r for r in ok if usable(out / r))
    left_app: dict[str, float] = {}
    for run_id in list(runs):
        silence = replay_silence_s(out / run_id)
        if silence <= TOUR_LEFT_APP_S:
            continue
        left_app[run_id] = round(silence, 1)
        runs.remove(run_id)
        retour = f"{run_id}x"
        log(f"{slug} {run_id}: no replay activity for {silence:.1f} s after the last step started; touring {retour}")
        if not (out / retour / "run.json").exists():
            before = {path: path.stat().st_size for path in receiver.out.glob("*/*.jsonl")}
            retour_cmd = [sys.executable, str(PLAYER_DIR / "drive" / "run.py"), "--build-version-id", build_id, "--endpoint", receiver.url,
                          "--arm", "replay", "--label", "m", "--run-id", retour, "--out", str(out), "--launch-env", "SESSION_REPLAY_TRACE=on",
                          "--scenario", str(APPS_DIR / slug / f"scenario-{slug}.json")]
            if run(retour_cmd, timeout=1800, check=False).returncode == 0:
                collect_receiver_logs(receiver, out, retour, before)
        if usable(out / retour) and (silence := replay_silence_s(out / retour)) <= TOUR_LEFT_APP_S:
            runs.append(retour)
        elif (out / retour / "run.json").exists():
            left_app[retour] = round(silence, 1) if usable(out / retour) else None
    runs.sort()
    state.set(left_app, "left_app", slug)
    state.set({"seed": seed, "prefix": prefix}, "tours", slug)
    state.set(runs, "runs", slug)
    log(f"toured {slug}: {len(runs)}/{n} usable runs ({', '.join(runs)})")
    return runs


PRIVACY_DIR: Path = EVAL_DIR / "privacy"
PRIVACY_SCENARIO: Path = PLAYER_DIR / "drive" / "scenario-privacy.json"
REPLAY_LAB: str = "replaylab"
PRIVACY_ROTATION: int = 4
PRIVACY_LAB_ARMS: dict[str, list[str]] = {"default": ["--arm", "default"], "none": ["--arm", "replay", "--masking", "none"]}

# Leak kinds an app is known to send at default privacy, reported as a known defect instead of failing the night
# (README: Privacy). Remove an entry when the SDK fix lands.
WEB_FIELDS_UNMASKED: tuple[str, ...] = ("web URL", "web id, class or data-*", "web style")
KNOWN_PRIVACY_DEFECTS: dict[str, tuple[str, ...]] = {"wikipedia": WEB_FIELDS_UNMASKED}


def privacy_rotation(apps: list[str], night: datetime.date) -> list[str]:
    """PRIVACY_ROTATION consecutive apps of the sorted set, from an offset that advances by PRIVACY_ROTATION each
    UTC day, so every app comes round within ceil(len(apps) / PRIVACY_ROTATION) nights."""
    ordered = sorted(apps)
    start = night.toordinal() * PRIVACY_ROTATION % len(ordered) if ordered else 0
    return [ordered[(start + i) % len(ordered)] for i in range(min(PRIVACY_ROTATION, len(ordered)))]


def privacy_tour(build_id: str, scenario: Path, receiver: Receiver, out: Path, run_id: str, arm: list[str],
                 broken: dict[str, float | None]) -> str | None:
    """One drive/run.py tour in `arm`, toured once more under run_id + "x" when it failed or left the app. Returns
    the usable run id, or None; `broken` collects each failed tour's replay silence (None when it never finished)."""
    for attempt in (run_id, f"{run_id}x"):
        if not (out / attempt / "run.json").exists():
            before = {path: path.stat().st_size for path in receiver.out.glob("*/*.jsonl")}
            cmd = [sys.executable, str(PLAYER_DIR / "drive" / "run.py"), "--build-version-id", build_id, "--endpoint", receiver.url,
                   *arm, "--run-id", attempt, "--out", str(out), "--scenario", str(scenario)]
            if run(cmd, timeout=1800, check=False).returncode == 0:
                collect_receiver_logs(receiver, out, attempt, before)
        if usable(out / attempt) and (silence := replay_silence_s(out / attempt)) <= TOUR_LEFT_APP_S:
            return attempt
        broken[attempt] = round(silence, 1) if usable(out / attempt) else None
        log(f"privacy tour {attempt} broken ({broken[attempt]} s without replay activity)")
    return None


def privacy_leaks(run_dir: Path, screens: Path | None, ground_truth: list[Path], known_defect_kinds: tuple[str, ...] = ()) -> dict[str, Any]:
    cmd = [*NICE, sys.executable, str(EVAL_DIR / "privacy_leaks.py"), str(run_dir), "--workers", "2",
           *[arg for kind in known_defect_kinds for arg in ("--known-defect-kind", kind)],
           *(["--screens", str(screens)] if screens else []), *(["--ground-truth", *map(str, ground_truth)] if ground_truth else [])]
    run(cmd, timeout=3600, check=False, env={"OPENBLAS_NUM_THREADS": "1", "OMP_NUM_THREADS": "1"})
    return json.loads((run_dir / "eval" / "privacy-leaks.json").read_text())


def privacy_check(run_dir: Path) -> dict[str, Any]:
    run([sys.executable, str(EVAL_DIR / "privacy_check.py"), str(run_dir), "--scenario", str(PRIVACY_SCENARIO)], check=False)
    return json.loads((run_dir / "eval" / "privacy.json").read_text())


def leak_summary(result: dict[str, Any]) -> dict[str, Any]:
    return {"leaks": len(result["leaks"]), "gating_leaks": result["gating_leaks"], "leak_kinds": result["leak_kinds"],
            "known_defect_kinds": result["known_defect_kinds"], "known_defect_leaks": result["known_defect_leaks"],
            "leaked": [[leak["word"], ", ".join(leak["kinds"]), leak["paths"][0]] for leak in result["leaks"]],
            "image_bytes": result["image_bytes"], "touch_samples": result["touch_samples"], "clicks": result["clicks"],
            "ocr_words": result["ground_truth"]["words"], "failures": result["failures"], "passed": result["passed"]}


RUN_INPUTS: tuple[str, ...] = ("logs.jsonl", "requests.jsonl", "perf.jsonl", "run.json", "recording.mp4")


def reuse_tours(earlier: Path, out: Path, state: State, keep_scores: bool = False) -> None:
    """Seeds `out` with an earlier run's SDK, builds and tours, so this run scores the same recordings again:
    each run's inputs are hard-linked (read-only to scoring) and its OCR cache copied. With `keep_scores`, the
    earlier run's frame and motion scores are copied too, so only time sync is measured again."""
    if state.get("runs"):
        return
    reference = State(earlier / "state.json")
    for key in ("sdk", "sdk_ref", "sdk_refname", "sdk_traced", "stamp", "builds", "tours", "runs"):
        if reference.get(key) is not None:
            state.data[key] = reference.get(key)
    for slug, runs in reference.get("runs").items():
        for run_id in runs:
            source, target = (earlier / "runs" / slug / run_id).resolve(), out / "runs" / slug / run_id
            (target / "eval" / "cache").mkdir(parents=True, exist_ok=True)
            for name in RUN_INPUTS:
                if (source / name).exists():
                    os.link(source / name, target / name)
            if (source / "revyl").is_dir():
                shutil.copytree(source / "revyl", target / "revyl", copy_function=os.link)
            for cache in (source / "eval" / "cache").glob("ocr-*.json"):
                shutil.copy2(cache, target / "eval" / "cache" / cache.name)
            if keep_scores:
                for scored in (source / "eval").iterdir():
                    if scored.is_file() and not scored.name.startswith("sync-"):
                        shutil.copy2(scored, target / "eval" / scored.name)
    state.set(str(earlier), "rescored_from")


def checkout_commit(path: Path) -> str:
    """The commit checked out where `path` lives: for V1_BIN and WEB_EMBED, the dev/session-replay-viewer commit."""
    path = path.resolve()
    return run(["git", "-C", str(path if path.is_dir() else path.parent), "rev-parse", "HEAD"]).stdout.strip()


NICE: list[str] = ["nice", "-n", "19"]


def score_run(slug: str, run_dir: Path, v1_bin: Path) -> None:
    """Scores one run at the lowest CPU priority, so live-sync measuring other apps' playback at the same time
    keeps its timing."""
    if not (run_dir / "eval" / "motion-v1.json").exists() or not (run_dir / "eval" / "summary.json").exists():
        screens = str(APPS_DIR / slug / f"screens-{slug}.json")
        env = {"OPENBLAS_NUM_THREADS": "1", "OMP_NUM_THREADS": "1", "V1_BIN": str(v1_bin)}
        run([*NICE, sys.executable, str(EVAL_DIR / "score_run.py"), str(run_dir), "--screens", screens], timeout=5400, env=env)
        run([*NICE, sys.executable, str(EVAL_DIR / "motion_score.py"), str(run_dir), "--viewer", "step", "--viewer", "v1",
             "--v1-bin", str(v1_bin), "--screens", screens], timeout=5400, env=env)
        for cache in (run_dir / "eval" / "cache").glob("motion-*"):
            shutil.rmtree(cache, ignore_errors=True)
    holes = run([*NICE, sys.executable, str(EVAL_DIR / "trace_holes.py"), str(run_dir)]).stdout.strip().splitlines()[-1]
    (run_dir / "eval" / "trace_holes.json").write_text(holes + "\n")
    log(f"scored {run_dir.name}")


SYNC_PASSES: int = 1
SYNC_BROWSERS: tuple[str, ...] = ("chromium", "webkit")
SYNC_METRICS: tuple[str, ...] = ("drift_p95_ms", "recovery_max_ms")
EVENT_OFFSET_PASSES: int = 1
EVENT_OFFSET_METRICS: tuple[str, ...] = ("event_offset_p50_ms", "event_offset_p95_ms")
EVENT_OFFSET_MIN_PAIRS: int = 3
EVENT_OFFSET_MIN_TRANSITIONS: int = 3


def tour_out(run_dir: Path, browser: str, n: int) -> Path:
    return run_dir / "eval" / (f"sync-tour-{browser}.json" if n == 1 else f"sync-tour-{browser}-{n}.json")


def event_offsets(slug: str, run_dir: Path, v1_bin: Path) -> dict[str, Any]:
    """eval/event_offset.py's pairing of each whole-tour samples file, scored again whenever one is newer."""
    path = run_dir / "eval" / "sync-event-offset.json"
    samples = list((run_dir / "eval").glob("sync-tour-*.samples.json"))
    if not path.exists() or any(s.stat().st_mtime > path.stat().st_mtime for s in samples):
        run([*NICE, sys.executable, str(EVAL_DIR / "event_offset.py"), str(run_dir), "--screens", str(APPS_DIR / slug / f"screens-{slug}.json"),
             "--v1-bin", str(v1_bin)], timeout=1800, env={"OPENBLAS_NUM_THREADS": "1", "OMP_NUM_THREADS": "1"})
    return json.loads(path.read_text())


def tour_pairs(run_dir: Path, offsets: dict[str, Any]) -> dict[str, list[list[Any]]]:
    """Each whole-tour samples file's matched [transition, offset ms] pairs, keyed "<browser>-<pass>"."""
    return {f"{browser}-{n}": [[p["transition"], p["offset_ms"]] for p in offsets[tour_out(run_dir, browser, n).stem]["pairs"] if "offset_ms" in p]
            for n in range(1, EVENT_OFFSET_PASSES + 1) for browser in SYNC_BROWSERS}


def sync_runs(entries: list[tuple[str, str, Path]], site: Path, v1_dist: Path, v1_bin: Path) -> dict[tuple[str, str], dict[str, Any]]:
    """Time sync on live playback: one h2h entry per run (that run as the C0 cell), measured in Chromium and WebKit.
    Drift and recovery come from SYNC_PASSES short scripted plays with disruptions; event offsets from
    EVENT_OFFSET_PASSES plays of the whole tour at 1x, so every scenario step's transitions are sampled. Returns each run's "passes" (each by browser) and "event_offset_pairs"."""
    rows, specs = [], []
    for slug, run_id, run_dir in entries:
        others = sorted(p.name for p in run_dir.parent.iterdir() if p.is_dir() and p.name != run_id and (p / "eval" / "motion-v1.json").exists())
        name = f"{slug}~{run_id}"
        rows += [{"app": name, "arm": "c0", "status": "ok", "run_id": run_id, "step_pixel_diff_motion": 0, "v1_pixel_diff_motion": ""},
                 {"app": name, "arm": "c1", "status": "ok", "run_id": (others or [run_id])[0], "step_pixel_diff_motion": "", "v1_pixel_diff_motion": 0}]
        specs += ["--app", f"{name}={run_dir.parent}"]
    site.mkdir(parents=True, exist_ok=True)
    with (site / "runs.csv").open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    run([sys.executable, str(PLAYER_DIR / "demo" / "build_h2h.py"), "--runs-csv", str(site / "runs.csv"), *specs,
         "--out", str(site), "--v1-dist", str(v1_dist)])
    link = site / "replay-player.js"
    if not link.exists():
        link.symlink_to(PLAYER_DIR / "replay-player.js")
    results: dict[tuple[str, str], dict[str, Any]] = {}
    for slug, run_id, run_dir in entries:
        outs = [{browser: run_dir / "eval" / (f"sync-{browser}.json" if n == 1 else f"sync-{browser}-{n}.json") for browser in SYNC_BROWSERS}
                for n in range(1, SYNC_PASSES + 1)]
        measurements = [*(("disrupt", browser, out) for measured in outs for browser, out in measured.items()),
                        *(("tour", browser, tour_out(run_dir, browser, n)) for n in range(1, EVENT_OFFSET_PASSES + 1) for browser in SYNC_BROWSERS)]
        for mode, browser, out in measurements:
            if not out.exists():
                run(["node", "e2e/live-sync.mjs", "--root", str(site), "--page", f"h2h.html?app={slug}~{run_id}", "--kind", "h2h",
                     "--browser", browser, "--decode", "match", "--mode", mode, "--out", str(out)], cwd=PLAYER_DIR, timeout=1200)
        results[(slug, run_id)] = {"passes": [{browser: json.loads(out.read_text()) for browser, out in measured.items()} for measured in outs],
                                   "event_offset_pairs": tour_pairs(run_dir, event_offsets(slug, run_dir, v1_bin))}
    return results


def sync_metrics(sync: dict[str, dict[str, Any]]) -> dict[str, float | None]:
    """One sync measurement of a run: the worse browser for each metric."""
    def worst(key: str, stat: str) -> float | None:
        values = [s[key][stat] for s in sync.values() if s[key][stat] is not None]
        return max(values) if values else None
    return {"drift_p95_ms": worst("driftReportedMs", "p95"), "recovery_max_ms": worst("recoveryMs", "max")}


def event_offset_fields(pairs: dict[str, list[list[Any]]], transitions: set[str] | None) -> dict[str, Any]:
    """A run's event offsets over the given named transitions (all when None), aggregated like the other sync
    metrics: each samples file's p50 and p95 (none under EVENT_OFFSET_MIN_PAIRS pairs), the worse browser per
    pass, the median of passes. `pairs` maps "<browser>-<pass>" to that file's [transition, offset ms] pairs."""
    kept = {name: [ms for transition, ms in file_pairs if transitions is None or transition in transitions] for name, file_pairs in pairs.items()}
    def quantile(values: list[float], p: int) -> float | None:
        return round(statistics.quantiles(values, n=100, method="inclusive")[p - 1], 1) if len(values) >= EVENT_OFFSET_MIN_PAIRS else None
    fields: dict[str, Any] = {"event_offset_transitions": len({transition for file_pairs in pairs.values() for transition, _ in file_pairs
                                                               if transitions is None or transition in transitions})}
    passes: dict[str, list[float | None]] = {}
    for metric, p in zip(EVENT_OFFSET_METRICS, (50, 95)):
        by_pass = [[v for name, ms in kept.items() if name.endswith(f"-{n}") and (v := quantile(ms, p)) is not None]
                   for n in range(1, EVENT_OFFSET_PASSES + 1)]
        passes[metric] = [max(values) if values else None for values in by_pass]
        present = [v for v in passes[metric] if v is not None]
        fields[metric] = round(statistics.median(present), 1) if present else None
    fields["event_offset_passes"] = passes
    return fields


def event_offsets_against(current: dict[str, dict[str, Any]], baseline: dict[str, Any] | None
                          ) -> tuple[dict[str, dict[str, Any]], dict[str, Any] | None, dict[str, dict[str, Any]]]:
    """Event offsets compared only over named transitions matched on both sides: each app's runs and its baseline
    runs are scored again over the transitions both matched, and `event_offset_missing` lists those matched on one
    side only. An app is inconclusive, with no event offset on either side, when any run of either side matched
    fewer than EVENT_OFFSET_MIN_TRANSITIONS of them."""
    current = json.loads(json.dumps(current))
    view = json.loads(json.dumps(baseline)) if baseline else None
    inconclusive: dict[str, dict[str, Any]] = {}
    for app, metrics in current.items():
        base_app = (view or {}).get("apps", {}).get(app)
        base_pairs = (base_app or {}).get("event_offset_pairs")
        named = lambda runs: {t for files in runs.values() for file_pairs in files.values() for t, _ in file_pairs}
        shared = named(metrics["event_offset_pairs"]) & named(base_pairs) if base_pairs else None
        if base_pairs:
            metrics["event_offset_missing"] = {"current_only": sorted(named(metrics["event_offset_pairs"]) - shared),
                                               "baseline_only": sorted(named(base_pairs) - shared)}
        runs = {run_id: event_offset_fields(pairs, shared) for run_id, pairs in metrics["event_offset_pairs"].items()}
        base_runs = {run_id: event_offset_fields(pairs, shared) for run_id, pairs in base_pairs.items()} if base_pairs else {}
        counts = {"current": [r["event_offset_transitions"] for r in runs.values()],
                  "baseline": [r["event_offset_transitions"] for r in base_runs.values()]}
        if min(counts["current"] + counts["baseline"]) < EVENT_OFFSET_MIN_TRANSITIONS:
            inconclusive[app] = {**counts, "shared": None if shared is None else len(shared)}
            for r in (*runs.values(), *base_runs.values()):
                r.update({m: None for m in EVENT_OFFSET_METRICS}, event_offset_passes={m: [None] * EVENT_OFFSET_PASSES for m in EVENT_OFFSET_METRICS})
        for run_id, r in runs.items():
            metrics["per_run"][run_id].update({m: r[m] for m in (*EVENT_OFFSET_METRICS, "event_offset_transitions")})
            metrics["per_run"][run_id]["sync_passes"].update(r["event_offset_passes"])
        for m in (*EVENT_OFFSET_METRICS, "event_offset_transitions"):
            metrics[m] = spread([r[m] for r in runs.values()])
            if base_runs:
                base_app[m] = spread([r[m] for r in base_runs.values()])
    return current, view, inconclusive


def run_metrics(run_dir: Path, sync: dict[str, Any]) -> dict[str, Any]:
    """A run's metrics from its scores and sync_runs' measurements. Each sync metric is the median of its passes;
    `sync_passes` keeps every pass's value."""
    summary = json.loads((run_dir / "eval" / "summary.json").read_text())
    motion = json.loads((run_dir / "eval" / "motion-v1.json").read_text())
    holes = json.loads((run_dir / "eval" / "trace_holes.json").read_text())
    every = summary.get("per_screen", {}).get("all", {})
    measured = [sync_metrics(p) for p in sync["passes"]]
    pairs = sync["event_offset_pairs"]
    offsets = event_offset_fields(pairs, None)
    def median_of_passes(metric: str) -> float | None:
        values = [m[metric] for m in measured if m[metric] is not None]
        return round(statistics.median(values), 1) if values else None
    samples = summary.get("samples", {})
    return {
        "replay_coverage": round(samples["scored"] / samples["total"], 4) if samples.get("total") else None,
        "pixel_diff_motion": motion.get("pixel_diff_motion"), "pixel_diff_still": motion.get("pixel_diff_still"),
        "pixel_diff_nontext_motion": motion.get("pixel_diff_nontext_motion"),
        "pixel_diff_nontext_still": motion.get("pixel_diff_nontext_still"),
        "text_recall": (every.get("text_recall") or {}).get("p50"),
        "text_recall_matched": (summary.get("text_recall_matched") or {}).get("mean"),
        "text_recall_native": (every.get("text_recall_native") or {}).get("p50"), "screen_agreement": (every.get("screen_agreement") or {}).get("rate"),
        "sdk_holes": holes.get("sdk_holes"), "sdk_gap_ms_max": holes.get("sdk_gap_ms_max"),
        "main_thread_gaps_over_1s": holes.get("main_thread_gaps_over_1s"),
        "main_queue_stalls": holes.get("main_queue_stalls"), "main_queue_stall_ms_max": holes.get("main_queue_stall_ms_max"),
        **{metric: median_of_passes(metric) for metric in SYNC_METRICS},
        **{metric: offsets[metric] for metric in EVENT_OFFSET_METRICS},
        "event_offset_transitions": offsets["event_offset_transitions"],
        "touches_matched": summary["alignment"].get("touches", {}).get("matched"),
        "sync_passes": {**{metric: [m[metric] for m in measured] for metric in SYNC_METRICS}, **offsets["event_offset_passes"]},
        "event_offset_pairs": pairs,
    }


def app_metrics(per_run: dict[str, dict[str, Any]]) -> dict[str, Any]:
    metrics: dict[str, Any] = {metric: spread([m[metric] for m in per_run.values()]) for metric in next(iter(per_run.values()))
                               if metric not in ("sync_passes", "event_offset_pairs")}
    metrics.update(runs=sorted(per_run), per_run={run_id: {k: v for k, v in m.items() if k != "event_offset_pairs"} for run_id, m in per_run.items()},
                   event_offset_pairs={run_id: m["event_offset_pairs"] for run_id, m in per_run.items()})
    return metrics


def spread(values: list[float | None]) -> dict[str, float | None]:
    present = [v for v in values if v is not None]
    if not present:
        return {"median": None, "min": None, "max": None, "n": 0}
    return {"median": round(statistics.median(present), 4), "min": round(min(present), 4), "max": round(max(present), 4), "n": len(present)}


PASS_CHECKED: tuple[str, ...] = ("event_offset_p50_ms", "event_offset_p95_ms")


def compare(current: dict[str, dict[str, dict[str, Any]]], baseline: dict[str, Any]) -> list[dict[str, Any]]:
    """Every metric whose median, and each run's value taken alone, moved past its threshold and out of the
    baseline's run range the same way, signed so that severity > 0 is a regression and < 0 an improvement, ranked
    by |severity|. One outlier run moves a median of 2 by itself. Changes of REPORTED_ONLY apps have gating False.

    An event offset moves only if every sync pass, taken alone, moves the same way: two live measurements of the
    same recordings differ by hundreds of ms at p95. A regression that takes the median over its bar from within
    it counts even when the passes disagree, if every run moved too."""
    def moved(value: float, before: dict[str, Any], direction: int, threshold: float) -> float | None:
        worse_by = (value - before["median"]) * -direction
        return worse_by if abs(worse_by) > threshold and (value > before["max"] or value < before["min"]) else None

    changes = []
    for app, metrics in current.items():
        base_app = baseline.get("apps", {}).get(app)
        if not base_app:
            continue
        for metric, (direction, threshold) in METRICS.items():
            now, before = metrics.get(metric, {}), base_app.get(metric, {})
            if now.get("median") is None or before.get("median") is None:
                continue
            worse_by = moved(now["median"], before, direction, threshold)
            if worse_by is not None and metric in PASS_CHECKED and "per_run" in metrics:
                passes = list(zip(*[m["sync_passes"][metric] for m in metrics["per_run"].values()]))
                by_pass = [moved(statistics.median(vs), before, direction, threshold)
                           for vs in ([v for v in values if v is not None] for values in passes) if vs]
                held = len(by_pass) == len(passes) and all(w is not None and (w > 0) == (worse_by > 0) for w in by_pass)
                crossed_bar = worse_by > 0 and before["median"] <= BARS[metric] < now["median"]
                if not (held or crossed_bar):
                    worse_by = None
            if worse_by is not None and "per_run" in metrics:
                each_run = [moved(m[metric], before, direction, threshold) if m.get(metric) is not None else None
                            for m in metrics["per_run"].values()]
                if not all(w is not None and (w > 0) == (worse_by > 0) for w in each_run):
                    worse_by = None
            if worse_by is not None:
                changes.append({"app": app, "metric": metric, "baseline": before["median"], "baseline_range": [before["min"], before["max"]],
                                "current": now["median"], "current_range": [now["min"], now["max"]],
                                "kind": "regression" if worse_by > 0 else "improvement", "severity": round(worse_by / threshold, 2),
                                "gating": app not in REPORTED_ONLY})
    return sorted(changes, key=lambda c: -abs(c["severity"]))


HISTORY_BRANCH: str = "dev/session-replay-eval-history"
HISTORY_FILE: str = "history.json"


def gate_cells(current: dict[str, dict[str, Any]], baseline: dict[str, Any], changes: list[dict[str, Any]]
               ) -> tuple[list[list[str]], list[list[str]]]:
    """Tonight's gating regressions and every gated [app, metric] cell that was compared at all."""
    flags = sorted([c["app"], c["metric"]] for c in changes if c["kind"] == "regression" and c["gating"])
    scored = sorted([app, metric] for app, metrics in current.items() if app not in REPORTED_ONLY
                    for metric in METRICS if metrics.get(metric, {}).get("median") is not None
                    and (baseline.get("apps", {}).get(app) or {}).get(metric, {}).get("median") is not None)
    return flags, scored


def app_inputs(slug: str) -> str:
    """A digest of what decides an app's scores besides the SDK and viewer: its build patch, pin, scenario and
    screens, every file in its eval/apps directory but the docs."""
    digest = hashlib.sha256()
    for path in sorted(p for p in (APPS_DIR / slug).iterdir() if p.is_file() and p.suffix != ".md"):
        digest.update(path.name.encode() + b"\0" + path.read_bytes() + b"\0")
    return digest.hexdigest()[:16]


def same_inputs_since(streak: list[dict[str, Any]], app: str) -> int:
    """Index of the first night of `streak` from which the app's inputs match the last night's: an app whose scenario,
    screens or build changed starts again at night 1 even while the candidate stays the same."""
    last = streak[-1].get("inputs", {}).get(app)
    start = len(streak) - 1
    while start > 0 and last is not None and streak[start - 1].get("inputs", {}).get(app) == last:
        start -= 1
    return start


def candidate_nights(nights: list[dict[str, Any]], sdk: str, viewer: str) -> list[dict[str, Any]]:
    """The nightlies of this SDK and viewer since the candidate last changed: a new candidate starts at night 1."""
    streak: list[dict[str, Any]] = []
    for night in nights:
        streak = [*streak, night] if (night["sdk"], night["viewer"]) == (sdk, viewer) else []
    return streak


def drifted(resolutions: list[dict[str, Any]], night: str) -> set[tuple[str, str]]:
    """Cells whose baseline a reference check found stale on or after `night`: flags raised up to then were content drift."""
    return {(r["app"], r["metric"]) for r in resolutions if r["kind"] == "content drift" and r["night"] >= night}


def flag_status(streak: list[dict[str, Any]], resolutions: list[dict[str, Any]]) -> tuple[set[tuple[str, str]], set[tuple[str, str]]]:
    """Confirmed and unconfirmed flags of the nights before the last. Each night's flag is settled by the next night of the
    same candidate that compared its cell: confirmed if flagged again, cleared if not; one never compared since is
    unconfirmed. A flag a reference check called content drift is cleared, and so is one raised before the app's
    inputs last changed."""
    confirmed: set[tuple[str, str]] = set()
    unconfirmed: set[tuple[str, str]] = set()
    since = {app: same_inputs_since(streak, app) for app in {flag[0] for night in streak for flag in night["flags"]}}
    for i, night in enumerate(streak[:-1]):
        for flag in night["flags"]:
            if i < since[flag[0]] or tuple(flag) in drifted(resolutions, night["out"]):
                continue
            settled_by = next((later for later in streak[i + 1:] if flag in later["scored"]), None)
            if settled_by is None:
                unconfirmed.add(tuple(flag))
            elif flag in settled_by["flags"]:
                confirmed.add(tuple(flag))
    return confirmed, unconfirmed


def pending_reference_checks(history: dict[str, Any], sdk: str, viewer: str, inputs: dict[str, str]) -> list[tuple[str, str]]:
    """Confirmed flags of this candidate, with tonight's app inputs, that no reference check has judged yet. The nights so
    far stand in for tonight."""
    streak = candidate_nights(history["nights"], sdk, viewer)
    resolutions = history.get("resolutions", [])
    confirmed, _ = flag_status([*streak, {"out": "", "flags": [], "scored": [], "inputs": inputs}], resolutions)
    judged = {(r["app"], r["metric"]) for r in resolutions
              if r["sdk"] == sdk and r["viewer"] == viewer and r.get("inputs") == inputs.get(r["app"])}
    return sorted(confirmed - judged)


def promotion_gate(streak: list[dict[str, Any]], resolutions: list[dict[str, Any]] | None = None) -> dict[str, Any]:
    """Whether the candidate of the last night in `streak` may promote. Any gating regression holds that night. A
    confirmed flag holds the candidate for good unless a reference check calls it content drift, and an unconfirmed
    one until a later night settles it, so no clean night promotes past an open flag."""
    tonight = streak[-1]
    confirmed, unconfirmed = flag_status(streak, resolutions or [])
    held = [reason for reason, items in (("tonight's regressions", tonight["flags"]), ("confirmed regressions", confirmed),
                                         ("unconfirmed earlier flags", unconfirmed), ("failed apps", tonight.get("failed")),
                                         ("privacy failures", tonight.get("privacy_failed"))) if items]
    return {"night": len(streak), "promotable": not held, "held_by": held, "confirmed": sorted(map(list, confirmed)),
            "unconfirmed": sorted(map(list, unconfirmed)), "nights": [n["out"] for n in streak]}


def with_rebaselines(baseline: dict[str, Any], history: dict[str, Any]) -> dict[str, Any]:
    """baseline.json with the app entries reference checks re-baselined since, for the baseline SDK and viewer they
    were measured against and the app's current inputs; a new baseline file or changed inputs supersede them."""
    merged = json.loads(json.dumps(baseline))
    for app, entry in history.get("baselines", {}).items():
        stamp = entry["rebaselined"]
        if (APPS_DIR / app).is_dir() and (stamp["baseline_sdk"], stamp["viewer"], stamp.get("inputs")) == (baseline.get("sdk"), baseline.get("viewer"), app_inputs(app)):
            merged["apps"][app] = entry
    return merged


def read_history(work: Path) -> tuple[dict[str, Any], str | None]:
    repo = work / "history"
    if not (repo / ".git").exists():
        run(["git", "init", "-q", str(repo)])
        run(["git", "-C", str(repo), "remote", "add", "origin", FORK_URL])
    head = remote_head(HISTORY_BRANCH)
    if not head:
        return {"nights": []}, None
    run(["git", "-C", str(repo), "fetch", "-q", "--depth", "1", "origin", head])
    return json.loads(run(["git", "-C", str(repo), "show", f"{head}:{HISTORY_FILE}"]).stdout), head


def write_history(work: Path, history: dict[str, Any], head: str | None, night: str) -> str:
    """Appends to dev/session-replay-eval-history on the fork, forward only, failing if it moved since it was read."""
    repo = work / "history"
    run(["git", "-C", str(repo), "checkout", "-q", "--force", "--detach", head] if head else
        ["git", "-C", str(repo), "checkout", "-q", "--orphan", f"history-{uuid.uuid4().hex[:6]}"])
    (repo / HISTORY_FILE).write_text(json.dumps(history, indent=1) + "\n")
    run(["git", "-C", str(repo), "add", HISTORY_FILE])
    run(["git", "-C", str(repo), "commit", "-q", "-m", f"chore(eval): record nightly gate {night}"])
    push_to_fork(repo, f"HEAD:refs/heads/{HISTORY_BRANCH}", f"--force-with-lease=refs/heads/{HISTORY_BRANCH}:{head or ''}")
    return run(["git", "-C", str(repo), "rev-parse", "HEAD"]).stdout.strip()


def bar_failures(current: dict[str, dict[str, dict[str, Any]]]) -> list[tuple[str, str, float, float]]:
    return [(app, metric, metrics[metric]["median"], bar) for app, metrics in current.items() for metric, bar in BARS.items()
            if metrics.get(metric, {}).get("median") is not None and metrics[metric]["median"] > bar]


def fmt(value: Any) -> str:
    return "–" if value is None else f"{value:.3f}".rstrip("0").rstrip(".") if isinstance(value, float) else str(value)


def write_report(out: Path, sdk: str, ref: str, viewer: str, current: dict[str, Any], changes: list[dict[str, Any]],
                 baseline: dict[str, Any] | None, failed: dict[str, str], inconclusive: dict[str, dict[str, Any]],
                 gate: dict[str, Any] | None = None, left_app: dict[str, dict[str, float | None]] | None = None,
                 privacy: dict[str, Any] | None = None) -> None:
    own_references = {app: entry["reference_sdk"] for app, entry in (baseline or {}).get("apps", {}).items()
                      if entry.get("reference_sdk") not in (None, baseline.get("sdk"))} if baseline else {}
    references = "".join(f" {app}'s reference SDK: {sha[:8]}." for app, sha in sorted(own_references.items()))
    lines = [f"# Session replay eval: {ref} ({sdk[:8]})", "", f"SDK: `{ref}` resolved to {sdk}.", "",
             f"Baseline: {baseline.get('sdk', '?')[:8] if baseline else 'none'}.{references} Viewer: {viewer[:8]}. "
             "n per app: runs listed below. Medians [min–max].", ""]
    if inconclusive:
        lines += [f"Event offset inconclusive (a run matched fewer than {EVENT_OFFSET_MIN_TRANSITIONS} named transitions shared with the "
                  "baseline; not scored): " + ", ".join(f"{app} (shared {c['shared']}, runs {c['current']}, baseline runs {c['baseline']})"
                                                     for app, c in sorted(inconclusive.items())) + ".", ""]
    regressions = [c for c in changes if c["kind"] == "regression" and c["gating"]]
    improvements = [c for c in changes if c["kind"] == "improvement" and c["gating"]]
    reported_only = [c for c in changes if not c["gating"]]
    if gate:
        lines += ["## Promotion gate", ""]
        if "error" in gate:
            lines += [f"Held: the gate history could not be read or written: {gate['error']}", ""]
        else:
            lines += [f"Night {gate['night']} of this SDK and viewer ({', '.join(gate['nights'])}). "
                      + ("Promotable." if gate["promotable"] else f"Held by {', '.join(gate['held_by'])}."), ""]
            lines += [f"- Confirmed regression (flagged on consecutive nights): {app} {metric}" for app, metric in gate["confirmed"]]
            lines += [f"- Unconfirmed earlier flag (not compared since): {app} {metric}" for app, metric in gate["unconfirmed"]]
            lines.append("")
            if gate.get("reference_checks") or gate.get("reference_unchecked"):
                lines += [f"### Reference checks on {(gate.get('reference_sdk') or '?')[:8]}", "",
                          "Each confirmed flag's app toured on the current -evaluated SDK: a shift there past the threshold means the "
                          "baseline went stale (content drift), so the app is re-baselined from these tours and the flag cleared; "
                          "otherwise the flag stands as a regression.", "",
                          "| App | Metric | Baseline | Reference [runs] | Verdict |", "|---|---|---|---|---|"]
                lines += [f"| {c['app']} | {c['metric']} | {fmt(c['baseline'])} | {fmt(c['reference'])} [{', '.join(c['runs'])}] | "
                          f"{'content drift: re-baselined, flag cleared' if c['kind'] == 'content drift' else 'regression stands'} |"
                          for c in gate.get("reference_checks", [])]
                lines += [f"| {app} | {metric} | – | {why} | not checked: flag stands, checked again next night |"
                          for app, metric, why in gate.get("reference_unchecked", [])]
                lines.append("")
    for title, rows in (("Regressions", regressions), ("Improvements", improvements),
                        (f"Reported only, not gated ({', '.join(f'{a}: {why}' for a, why in sorted(REPORTED_ONLY.items()))})", reported_only)):
        lines += [f"## {title} ({len(rows)})", ""]
        if rows:
            lines += ["| Rank | App | Metric | Baseline [range] | Now [range] | Severity |", "|---|---|---|---|---|---|"]
            lines += [f"| {i + 1} | {c['app']} | {c['metric']} | {fmt(c['baseline'])} [{fmt(c['baseline_range'][0])}–{fmt(c['baseline_range'][1])}] | "
                      f"{fmt(c['current'])} [{fmt(c['current_range'][0])}–{fmt(c['current_range'][1])}] | {c['severity']:+.1f} |" for i, c in enumerate(rows)]
        lines.append("")
    defects = {app: entry["known_defect"] for app, entry in (baseline or {}).get("apps", {}).items() if entry.get("known_defect")}
    if defects:
        lines += ["## Known defects, not gated", "",
                  "These apps are compared above against their reference SDK, whose replay already has the defect. Absolute change "
                  "against the baseline SDK:", "", "| App | Metric | Baseline SDK | Reference SDK | Now | Now − baseline SDK |", "|---|---|---|---|---|---|"]
        for app, defect in sorted(defects.items()):
            for metric, before in defect["medians"].items():
                now = (current.get(app) or {}).get(metric, {}).get("median")
                reference = baseline["apps"][app].get(metric, {}).get("median")
                lines.append(f"| {app} | {metric} | {fmt(before)} ({defect['sdk'][:8]}) | {fmt(reference)} ({baseline['apps'][app]['reference_sdk'][:8]}) | "
                             f"{fmt(now)} | {fmt(None if now is None else round(now - before, 4))} |")
        lines.append("")
    stalls = {app: [(run_id, m["main_queue_stalls"], m["main_queue_stall_ms_max"]) for run_id, m in metrics["per_run"].items() if m.get("main_queue_stalls")]
              for app, metrics in current.items()}
    lines += ["## Main-queue stalls, not gated", "",
              "Capture gaps of 1 s or more that the app's main queue held: the gap minus the longest main-queue ping lateness inside it is under 1 s.", ""]
    lines += [f"- {app}: " + ", ".join(f"{run_id} {count} (longest {fmt(longest)} ms)" for run_id, count, longest in rows)
              for app, rows in sorted(stalls.items()) if rows] or ["- none"]
    lines.append("")
    broken = {app: runs for app, runs in (left_app or {}).items() if runs}
    lines += ["## Tours that left the app, not scored", "",
              f"No replay snapshot or mutation for over {TOUR_LEFT_APP_S:g} s after the last step started; each found while touring was toured once more in its arm.", ""]
    lines += [f"- {app}: " + ", ".join(f"{run_id} ({fmt(silence)} s)" for run_id, silence in sorted(runs.items())) for app, runs in sorted(broken.items())] or ["- none"]
    lines.append("")
    if privacy:
        lines += privacy_report(privacy)
    lines += ["## Time-sync bar failures", ""]
    lines += [f"- {app} {metric}: {fmt(value)} > {bar}" for app, metric, value, bar in bar_failures(current)] or ["- none"]
    lines += ["", "## Per app", "", "| App | Runs | Replay coverage | Pixel diff motion | Pixel diff still | Non-text pixel diff motion | Non-text pixel diff still | Text recall | Matched text recall | Native text recall | Screen agree | SDK holes | Max SDK gap ms | Drift p95 | Event offset p50 / p95 | Recovery max |",
              "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    cell = lambda m: f"{fmt(m['median'])} [{fmt(m['min'])}–{fmt(m['max'])}]"
    for app, metrics in sorted(current.items()):
        lines.append(f"| {app} | {', '.join(metrics['runs'])} | {cell(metrics['replay_coverage'])} | {cell(metrics['pixel_diff_motion'])} | {cell(metrics['pixel_diff_still'])} | "
                     f"{cell(metrics['pixel_diff_nontext_motion'])} | {cell(metrics['pixel_diff_nontext_still'])} | "
                     f"{cell(metrics['text_recall'])} | {cell(metrics['text_recall_matched'])} | {cell(metrics['text_recall_native'])} | {cell(metrics['screen_agreement'])} | {fmt(metrics['sdk_holes']['max'])} | "
                     f"{fmt(metrics['sdk_gap_ms_max']['max'])} | {fmt(metrics['drift_p95_ms']['max'])} | "
                     f"{fmt(metrics['event_offset_p50_ms']['median'])} / {fmt(metrics['event_offset_p95_ms']['median'])} | {fmt(metrics['recovery_max_ms']['max'])} |")
    if failed:
        lines += ["", "## Failed apps", ""] + [f"- {app}: {reason}" for app, reason in failed.items()]
    (out / "report.md").write_text("\n".join(lines) + "\n")


def privacy_report(privacy: dict[str, Any]) -> list[str]:
    lines = ["## Privacy", "",
             f"{'Failed: ' + ', '.join(privacy['failed']) + '.' if privacy['failed'] else 'Passed.'} Any failure holds promotion. "
             "Replay Lab: privacy-v1 through privacy_check.py at the SDK's default privacy and with masking none, plus the "
             "leak check on the default tour. Rotation: one tour per app at the SDK's default privacy (no ReplayPrivacy "
             "override, touches off); a leak is an on-screen OCR word of 4 or more characters found verbatim in a record, and "
             "fails the tour unless found only in fields the screen doesn't fill (resource attributes, controller types, SDK labels, web tag names, "
             "RDFa vocabulary and viewport meta content) "
             "or in an app's known-defect kinds, listed below.", "",
             "| Tour | Run | Leaks | Image bytes | Touch samples | Clicks | Failures |", "|---|---|---|---|---|---|---|"]
    for name, entry in sorted(privacy["tours"].items()):
        leaked = ", ".join(f"`{word}` ({kinds}: {path})" for word, kinds, path in entry.get("leaked", [])[:8])
        failures = "; ".join(entry.get("failures", [])[:6])
        kinds = ", ".join(f"{kind} {count}" for kind, count in entry.get("leak_kinds", {}).items())
        lines.append(f"| {name} | {entry.get('run') or '–'} | {fmt(entry.get('leaks'))}{' (' + kinds + ')' if kinds else ''}{': ' + leaked if leaked else ''} | {fmt(entry.get('image_bytes'))} | "
                     f"{fmt(entry.get('touch_samples'))} | {fmt(entry.get('clicks'))} | {failures or '–'} |")
    known = {name: entry for name, entry in privacy["tours"].items() if entry.get("known_defect_kinds")}
    if known:
        lines += ["", "Known privacy defects, reported and not gated until the SDK fix lands: " + "; ".join(
            f"{name}: {entry['known_defect_leaks']} leaks only in {', '.join(entry['known_defect_kinds'])}" for name, entry in sorted(known.items()))]
    broken = {name: entry["broken"] for name, entry in privacy["tours"].items() if entry.get("broken")}
    if broken:
        lines += ["", "Broken privacy tours, toured once more: " + "; ".join(f"{name}: {', '.join(runs)}" for name, runs in sorted(broken.items()))]
    return lines + [""]


class Slots:
    """Revyl sessions and builds share one budget: a build holds one slot, a tour one per parallel run."""

    def __init__(self, total: int) -> None:
        self.free = total
        self.cond = threading.Condition()

    def hold(self, count: int) -> "Slots._Held":
        return Slots._Held(self, count)

    class _Held:
        def __init__(self, slots: "Slots", count: int) -> None:
            self.slots, self.count = slots, count

        def __enter__(self) -> None:
            with self.slots.cond:
                self.slots.cond.wait_for(lambda: self.slots.free >= self.count)
                self.slots.free -= self.count

        def __exit__(self, *exc: object) -> None:
            with self.slots.cond:
                self.slots.free += self.count
                self.slots.cond.notify_all()


def parallel(fn: Callable[..., Any], items: list[Any], workers: int) -> dict[Any, Any]:
    results: dict[Any, Any] = {}
    with cf.ThreadPoolExecutor(max(1, workers)) as pool:
        futures = {pool.submit(fn, item): item for item in items}
        for future in cf.as_completed(futures):
            item = futures[future]
            try:
                results[item] = future.result()
            except Exception as error:
                results[item] = error
                log(f"{item}: {error}")
    return results


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--sdk-ref", help="branch, tag or 40-hex commit on williazz/opentelemetry-swift")
    p.add_argument("--out", required=True, type=Path)
    p.add_argument("--apps", default="all")
    p.add_argument("--n", type=int, default=2, help="runs per app (2 keeps all apps inside a 6 h nightly on 16 CPUs)")
    p.add_argument("--baseline", type=Path, default=CI_DIR / "baseline.json")
    p.add_argument("--write-baseline", type=Path)
    p.add_argument("--sessions", type=int, default=2, help="Revyl simulator sessions at once (up to 3 per app)")
    p.add_argument("--builds", type=int, help="ignored: builds share the --sessions slots")
    p.add_argument("--score-workers", type=int, default=max(1, (os.cpu_count() or 2) - 1))
    p.add_argument("--sync-workers", type=int, default=2, help="apps whose time sync is measured at once, as soon as their runs are scored")
    p.add_argument("--v1-bin", type=Path, default=Path(os.environ.get("V1_BIN", "")))
    p.add_argument("--fail-on-regression", action="store_true")
    p.add_argument("--no-trace", action="store_true", help="build --sdk-ref as is, without eval/ci/trace")
    p.add_argument("--promote", action="store_true",
                   help="record this nightly's gating regressions on dev/session-replay-eval-history and, when the promotion "
                        "gate passes (README: Promotion), move dev/session-replay-evaluated and dev/session-replay-viewer-evaluated "
                        "forward to the SDK and viewer commits it evaluated")
    p.add_argument("--rescore", type=Path, metavar="EARLIER_OUT",
                   help="score an earlier run's tours again with this viewer, with no Revyl session or tunnel")
    p.add_argument("--privacy", action="store_true",
                   help="also tour the Replay Lab's privacy-v1 scenario and a rotation of PRIVACY_ROTATION apps at the SDK's "
                        "default privacy; on with --promote, where any privacy failure holds promotion (README: Privacy)")
    p.add_argument("--resync", action="store_true",
                   help="with --rescore: keep the earlier run's frame and motion scores and measure only time sync again")
    a = p.parse_args()
    if a.resync and not a.rescore:
        raise SystemExit("--resync needs --rescore")
    if a.privacy and a.rescore:
        raise SystemExit("--privacy tours on Revyl, so it can't --rescore")
    a.privacy = a.privacy or a.promote
    if a.rescore:
        if a.promote:
            raise SystemExit("--rescore evaluates no new tours, so it can't --promote")
        reference = State(a.rescore.expanduser().resolve() / "state.json")
        if not reference.get("runs"):
            raise SystemExit(f"{a.rescore} has no toured runs in state.json")
        try:
            named = resolve_sdk(a.sdk_ref)[0] if a.sdk_ref else reference.get("sdk")
        except RefError as error:
            log(f"infra: {error}")
            sys.exit(4)
        if named != reference.get("sdk"):
            raise SystemExit(f"--sdk-ref {a.sdk_ref} is not the SDK {a.rescore} toured ({reference.get('sdk')})")
        a.sdk_ref = reference.get("sdk_ref")
        a.n = max(len(runs) for runs in reference.get("runs").values())
    elif not a.sdk_ref:
        raise SystemExit("--sdk-ref is required")
    if a.promote and (a.sdk_ref != "dev/session-replay" or a.apps != "all"):
        raise SystemExit("--promote evaluates dev/session-replay with every app: pass --sdk-ref dev/session-replay --apps all")
    if not a.v1_bin.is_file():
        raise SystemExit("--v1-bin (or V1_BIN) must point at the viewer's bin/otel-session-replay.mjs")
    for tool in ("node", "tesseract", "ffmpeg", "git") if a.rescore else ("revyl", "cloudflared", "node", "tesseract", "ffmpeg", "git", "curl"):
        if not shutil.which(tool):
            raise SystemExit(f"missing prerequisite: {tool}")
    if not a.rescore and not os.environ.get("REVYL_API_KEY"):
        raise SystemExit("REVYL_API_KEY is not set")

    out = a.out.expanduser().resolve()
    out.mkdir(parents=True, exist_ok=True)
    viewer = checkout_commit(a.v1_bin)
    embed = os.environ.get("WEB_EMBED")
    if not embed or checkout_commit(Path(embed)) != viewer:
        raise SystemExit(f"WEB_EMBED must be the embed built from the same viewer commit as --v1-bin ({viewer}): eval/ci/setup.sh")
    baseline = json.loads(a.baseline.read_text()) if a.baseline and a.baseline.exists() else None
    if baseline and not a.write_baseline and baseline.get("viewer") != viewer:
        message = (f"the viewer that scores this run ({viewer}) is not the one {a.baseline.name} was scored with "
                   f"({baseline.get('viewer')}): metrics would move with the viewer, not the SDK. Re-baseline with "
                   f"--write-baseline, or pin VIEWER_REF={baseline.get('viewer')} for eval/ci/setup.sh.")
        log(f"viewer mismatch: {message}")
        (out / "report.md").write_text(f"# Session replay eval: {a.sdk_ref}\n\n## Viewer mismatch\n\n{message}\n")
        (out / "results.json").write_text(json.dumps({"sdk_ref": a.sdk_ref, "viewer": viewer, "viewer_mismatch": message}, indent=1))
        sys.exit(5)
    state = State(out / "state.json")
    if state.get("viewer") not in (None, viewer):
        message = (f"{out} was scored with viewer {state.get('viewer')}, not {viewer}: resume with that viewer "
                   f"(VIEWER_REF={state.get('viewer')} eval/ci/setup.sh) or pass a new --out")
        log(f"viewer mismatch: {message}")
        (out / "report.md").write_text(f"# Session replay eval: {a.sdk_ref}\n\n## Viewer mismatch\n\n{message}\n")
        sys.exit(5)
    state.set(viewer, "viewer")
    if a.rescore:
        earlier = a.rescore.expanduser().resolve()
        if a.resync:
            scored_with = State(earlier / "state.json").get("viewer") or (
                json.loads((earlier / "results.json").read_text()).get("viewer") if (earlier / "results.json").exists() else None)
            if scored_with != viewer:
                raise SystemExit(f"--resync keeps scores from viewer {scored_with}, not this run's {viewer}: drop --resync")
        reuse_tours(earlier, out, state, keep_scores=a.resync)
    if not state.get("sdk"):
        try:
            sdk, sdk_refname = resolve_sdk(a.sdk_ref)
        except RefError as error:
            message = f"infra: {error}"
            log(message)
            (out / "report.md").write_text(f"# Session replay eval: {a.sdk_ref}\n\n## Infra failure\n\n{message}\n")
            (out / "results.json").write_text(json.dumps({"sdk_ref": a.sdk_ref, "infra_failure": message}, indent=1))
            sys.exit(4)
        state.set(sdk_refname, "sdk_refname")
        state.set(sdk, "sdk")
        state.set(a.sdk_ref, "sdk_ref")
    elif a.sdk_ref != state.get("sdk_ref"):
        raise SystemExit(f"{out} is a run of --sdk-ref {state.get('sdk_ref')}, not {a.sdk_ref}: pass a new --out")
    sdk = state.get("sdk")
    sdk_refname = state.get("sdk_refname") or state.get("sdk_ref")
    stamp = state.get("stamp") or uuid.uuid4().hex[:4]
    state.set(stamp, "stamp")
    apps = discover_apps(a.apps)
    if a.rescore:
        apps = [slug for slug in apps if state.get("runs", slug)]
    log(f"SDK {sdk_refname} = {sdk}; apps: {', '.join(apps)}")
    if a.privacy and state.get("privacy_rotation") is None:
        state.set(privacy_rotation(apps, datetime.datetime.now(datetime.timezone.utc).date()), "privacy_rotation")
    privacy_apps: list[str] = state.get("privacy_rotation") or [] if a.privacy else []
    privacy_out = out / "privacy"
    failed: dict[str, str] = {}
    build_sdk = sdk if a.no_trace else state.get("sdk_traced")
    if not build_sdk:
        try:
            build_sdk = traced_sdk(sdk, out)
        except TraceError as error:
            message = f"infra: the eval's scheduler trace does not apply to {sdk}: {error}"
            log(message)
            (out / "report.md").write_text(f"# Session replay eval: {a.sdk_ref} ({sdk[:8]})\n\n## Infra failure\n\n{message}\n")
            (out / "results.json").write_text(json.dumps({"sdk": sdk, "sdk_ref": a.sdk_ref, "infra_failure": message}, indent=1))
            sys.exit(4)
        state.set(build_sdk, "sdk_traced")
    if build_sdk != sdk:
        log(f"traced SDK {build_sdk}")

    pending: list[tuple[str, str]] = []
    inputs = {slug: app_inputs(slug) for slug in apps}
    if a.promote:
        try:
            history, _ = read_history(out)
            baseline = with_rebaselines(baseline, history) if baseline else baseline
            pending = [(app, metric) for app, metric in pending_reference_checks(history, sdk, viewer, inputs) if app in apps]
        except RuntimeError as error:
            log(f"gate history unreadable before touring, so no reference check tonight: {error}")
    reference_apps = sorted({app for app, _ in pending})
    reference_out = out / "reference"
    reference_state = State(reference_out / "state.json") if reference_apps else state
    reference_sdk: str | None = None
    reference_failed: dict[str, str] = {}
    lines: dict[str, tuple[Path, State, str | None, Path, str]] = {"candidate": (out, state, build_sdk, out / "runs", stamp)}
    if reference_apps:
        reference_out.mkdir(exist_ok=True)
        reference_sdk = reference_state.get("sdk") or remote_head("dev/session-replay-evaluated")
        reference_state.set(reference_sdk, "sdk")
        reference_stamp = reference_state.get("stamp") or uuid.uuid4().hex[:4]
        reference_state.set(reference_stamp, "stamp")
        try:
            if not reference_sdk:
                raise TraceError("dev/session-replay-evaluated is not on the fork")
            reference_build_sdk = reference_state.get("sdk_traced") or traced_sdk(reference_sdk, reference_out)
            reference_state.set(reference_build_sdk, "sdk_traced")
            lines["reference"] = (reference_out, reference_state, reference_build_sdk, reference_out / "runs", reference_stamp)
            log(f"reference checks on {reference_sdk} for {', '.join(f'{app} {metric}' for app, metric in pending)}")
        except TraceError as error:
            reference_failed.update({app: f"trace: {error}" for app in reference_apps})

    runs_root = out / "runs"
    builds: dict[tuple[str, str], str] = {}
    slots = Slots(max(1, a.sessions))
    tour_sessions = max(1, min(a.n, 3, a.sessions))
    scoring: dict[tuple[str, str, Path], cf.Future[None]] = {}
    syncing: dict[tuple[str, str], cf.Future[dict[tuple[str, str], dict[str, Any]]]] = {}
    v1_dist = a.v1_bin.resolve().parent.parent / "dist"

    def sync_app(slug: str, app_entries: list[tuple[str, str, Path]], work: Path) -> dict[tuple[str, str], dict[str, Any]]:
        """One app's time sync, once all its runs are scored, while later apps tour."""
        cf.wait([scoring[e] for e in app_entries])
        for entry in app_entries:
            if scoring[entry].exception():
                log(f"{entry}: {scoring[entry].exception()}")
        scored = [e for e in app_entries if not scoring[e].exception()]
        return sync_runs(scored, work / "sync-site" / slug, v1_dist, a.v1_bin) if scored else {}

    privacy_jobs: dict[str, cf.Future[dict[str, dict[str, Any]]]] = {}

    with cf.ThreadPoolExecutor(max(1, a.score_workers)) as scorer, cf.ThreadPoolExecutor(max(1, a.sync_workers)) as syncer, \
            cf.ThreadPoolExecutor(2) as checker:
        def stored_privacy_tour(name: str, build_id: str, scenario: Path, root: Path, run_id: str, arm: list[str]) -> dict[str, Any]:
            if state.get("privacy_runs", name) is None:
                broken: dict[str, float | None] = {}
                with slots.hold(1):
                    usable_run = privacy_tour(build_id, scenario, receiver, root, run_id, arm, broken)
                state.set({"run": usable_run, "broken": sorted(broken)}, "privacy_runs", name)
            return state.get("privacy_runs", name)

        def replay_lab_privacy() -> list[str]:
            """Builds the Replay Lab and tours privacy-v1 in each PRIVACY_LAB_ARMS arm; queues their checks."""
            with slots.hold(1):
                lab_build = build_app(REPLAY_LAB, build_sdk, out, state, PRIVACY_DIR)
            lab_tours = {arm: stored_privacy_tour(f"privacy-v1 {arm}", lab_build, PRIVACY_SCENARIO, privacy_out / REPLAY_LAB,
                                              f"lab{stamp}{arm[0]}", arm_args) for arm, arm_args in PRIVACY_LAB_ARMS.items()}

            def check() -> dict[str, dict[str, Any]]:
                entries: dict[str, dict[str, Any]] = {}
                for arm, tour in lab_tours.items():
                    if not tour["run"]:
                        entries[f"privacy-v1 {arm}"] = {**tour, "failures": ["unmeasured: no usable tour"], "passed": False}
                        continue
                    run_dir = privacy_out / REPLAY_LAB / tour["run"]
                    checked = privacy_check(run_dir)
                    entry = {**tour, "touch_samples": checked["touch_samples"], "clicks": checked["clicks"],
                             "failures": checked["failures"], "passed": checked["passed"]}
                    if arm == "default":
                        leaks = leak_summary(privacy_leaks(run_dir, None, []))
                        entry = {**entry, **{k: v for k, v in leaks.items() if k not in ("failures", "passed")},
                                 "failures": [*checked["failures"], *leaks["failures"]], "passed": checked["passed"] and leaks["passed"]}
                    entries[f"privacy-v1 {arm}"] = entry
                return entries

            privacy_jobs[REPLAY_LAB] = checker.submit(check)
            return [tour["run"] for tour in lab_tours.values() if tour["run"]]

        def rotation_privacy(slug: str, build_id: str, app_entries: list[tuple[str, str, Path]]) -> None:
            """Tours one rotation app once at the SDK's default privacy; queues its leak check against the OCR of
            that tour and of the app's scored candidate tours."""
            tour = stored_privacy_tour(slug, build_id, APPS_DIR / slug / f"scenario-{slug}.json", privacy_out / slug,
                                       f"{run_prefix(slug)}{stamp}p", ["--arm", "default"])

            def check() -> dict[str, dict[str, Any]]:
                cf.wait([scoring[e] for e in app_entries])
                if not tour["run"]:
                    return {slug: {**tour, "failures": ["unmeasured: no usable tour"], "passed": False}}
                scored = [e[2] for e in app_entries if not scoring[e].exception()]
                result = privacy_leaks(privacy_out / slug / tour["run"], APPS_DIR / slug / f"screens-{slug}.json", scored,
                                       KNOWN_PRIVACY_DEFECTS.get(slug, ()))
                return {slug: {**tour, **leak_summary(result)}}

            privacy_jobs[slug] = checker.submit(check)

        def build_tour_score(item: tuple[str, str]) -> list[str]:
            """Builds, tours and queues scoring of one app on the candidate SDK, or on the reference SDK for a reference check."""
            line, slug = item
            if line == "privacy":
                return replay_lab_privacy()
            work, line_state, line_sdk, root, line_stamp = lines[line]
            lost = failed if line == "candidate" else reference_failed
            try:
                with slots.hold(1):
                    builds[item] = build_app(slug, line_sdk, work, line_state)
            except Exception as error:
                lost[slug] = f"build: {error}"
                raise
            with slots.hold(tour_sessions):
                runs = tour_app(slug, builds[item], a.n, tour_sessions, receiver, root, line_stamp, line_state)
            left = {run_id: round(silence, 1) for run_id in runs if (silence := replay_silence_s(root / slug / run_id)) > TOUR_LEFT_APP_S}
            if left:
                log(f"{slug}: not scoring {', '.join(left)}, which left the app")
                line_state.set({**(line_state.get("left_app", slug) or {}), **left}, "left_app", slug)
                runs = [run_id for run_id in runs if run_id not in left]
            app_entries = [(slug, run_id, root / slug / run_id) for run_id in runs]
            for entry in app_entries:
                scoring[entry] = scorer.submit(score_run, slug, entry[2], a.v1_bin)
            syncing[item] = syncer.submit(sync_app, slug, app_entries, work)
            if line == "candidate" and slug in privacy_apps:
                rotation_privacy(slug, builds[item], app_entries)
            return runs

        items = ([("privacy", REPLAY_LAB)] if a.privacy else []) + [("reference", slug) for slug in reference_apps if "reference" in lines] + \
            [("candidate", slug) for slug in apps]
        with contextlib.nullcontext(None) if a.rescore else Receiver(out / "receiver") as receiver:
            tours = parallel(build_tour_score, items, max(1, a.sessions))
        sync: dict[tuple[str, str], dict[str, Any]] = {}
        for (line, slug), job in syncing.items():
            if job.exception():
                log(f"{slug} sync: {job.exception()}")
                (failed if line == "candidate" else reference_failed).setdefault(slug, f"sync: {job.exception()}")
            else:
                sync.update(job.result())
    privacy: dict[str, Any] | None = None
    if a.privacy:
        privacy_tours: dict[str, dict[str, Any]] = {}
        for name, job in privacy_jobs.items():
            if job.exception():
                log(f"privacy {name}: {job.exception()}")
                privacy_tours[name] = {"failures": [f"check: {job.exception()}"], "passed": False}
            else:
                privacy_tours.update(job.result())
        for name in [f"privacy-v1 {arm}" for arm in PRIVACY_LAB_ARMS] + privacy_apps:
            if name in privacy_tours:
                continue
            source = tours.get(("privacy", REPLAY_LAB) if name.startswith("privacy-v1") else ("candidate", name))
            why = failed.get(name) or (str(source) if isinstance(source, Exception) else "not toured")
            privacy_tours[name] = {"run": None, "failures": [f"unmeasured: {why}"], "passed": False}
        privacy = {"rotation": privacy_apps, "tours": privacy_tours,
                   "failed": sorted(name for name, entry in privacy_tours.items() if not entry["passed"])}
    for (line, slug), result in tours.items():
        if line == "privacy":
            continue
        lost = failed if line == "candidate" else reference_failed
        if slug not in lost and (isinstance(result, Exception) or not result):
            lost[slug] = f"tour: {result or 'no usable run'}"

    def line_metrics(line: str, slugs: list[str], lost: dict[str, str]) -> dict[str, dict[str, Any]]:
        root = lines[line][3]
        metrics: dict[str, dict[str, Any]] = {}
        for slug in slugs:
            per_run = {run_id: run_metrics(run_dir, sync[(s, run_id)]) for s, run_id, run_dir in scoring
                       if s == slug and run_dir.parent.parent == root and (s, run_id) in sync}
            if not per_run:
                lost[slug] = "no scored run"
                continue
            metrics[slug] = app_metrics(per_run)
            metrics[slug]["build_version_id"] = builds[(line, slug)]
        return metrics

    current = line_metrics("candidate", [slug for slug in apps if slug not in failed], failed)
    reference_checks: list[dict[str, Any]] = []
    rebaselined: dict[str, dict[str, Any]] = {}
    if "reference" in lines and baseline:
        reference = line_metrics("reference", [slug for slug in reference_apps if slug not in reference_failed], reference_failed)
        reference_view, reference_baseline, _ = event_offsets_against(reference, baseline)
        reference_changes = compare(reference_view, reference_baseline)
        for app, metric in pending:
            if app not in reference_view or reference_view[app].get(metric, {}).get("median") is None:
                continue
            shifted = any(c["app"] == app and c["metric"] == metric and c["kind"] == "regression" for c in reference_changes)
            reference_checks.append({"night": out.name, "sdk": sdk, "viewer": viewer, "app": app, "metric": metric,
                                     "kind": "content drift" if shifted else "regression", "reference_sdk": reference_sdk, "inputs": inputs[app],
                                     "runs": reference_view[app]["runs"], "baseline": reference_baseline["apps"][app][metric]["median"],
                                     "reference": reference_view[app][metric]["median"]})
        for app in sorted({check["app"] for check in reference_checks if check["kind"] == "content drift"}):
            rebaselined[app] = {**{m: v for m, v in reference[app].items() if m != "per_run"}, "reference_sdk": reference_sdk,
                                "rebaselined": {"night": out.name, "reason": "content drift", "baseline_sdk": baseline.get("sdk"), "viewer": baseline.get("viewer"), "inputs": inputs[app],
                                                "metrics": [c["metric"] for c in reference_checks if c["app"] == app and c["kind"] == "content drift"]}}
        baseline = {**baseline, "apps": {**baseline["apps"], **rebaselined}}
    compared, baseline_view, inconclusive = event_offsets_against(current, baseline)
    changes = compare(compared, baseline_view) if baseline_view else []
    left_app = {slug: state.get("left_app", slug) or {} for slug in apps}
    regressed = any(c["kind"] == "regression" and c["gating"] for c in changes)
    gate: dict[str, Any] | None = None
    if a.promote:
        flags, scored = gate_cells(compared, baseline_view or {}, changes)
        night = {"out": out.name, "sdk": sdk, "viewer": viewer, "flags": flags, "scored": scored, "failed": sorted(failed), "inputs": inputs,
                 **({"privacy_failed": privacy["failed"]} if privacy else {})}
        try:
            history, head = read_history(out)
            nights = [n for n in history["nights"] if (n["out"], n["sdk"]) != (out.name, sdk)] + [night]
            resolutions = [r for r in history.get("resolutions", []) if (r["night"], r["sdk"]) != (out.name, sdk)] + reference_checks
            gate = promotion_gate(candidate_nights(nights, sdk, viewer), resolutions)
            judged = {(c["app"], c["metric"]) for c in reference_checks}
            gate.update(reference_sdk=reference_sdk, reference_checks=reference_checks,
                        reference_unchecked=[[app, metric, reference_failed.get(app, "not measured")] for app, metric in pending if (app, metric) not in judged])
            gate["history"] = write_history(out, {"nights": nights, "resolutions": resolutions,
                                                  "baselines": {**history.get("baselines", {}), **rebaselined}}, head, out.name)
        except RuntimeError as error:
            gate = {"error": str(error), "promotable": False}
    results = {"sdk": sdk, "sdk_ref": a.sdk_ref, "sdk_refname": sdk_refname, "sdk_built": build_sdk, "viewer": viewer, "n": a.n, "apps": compared, "changes": changes, "failed": failed,
               "bar_failures": bar_failures(compared), "event_offset_inconclusive": inconclusive, "left_app": left_app, "gate": gate,
               "privacy": privacy}
    (out / "results.json").write_text(json.dumps(results, indent=1))
    write_report(out, sdk, sdk_refname, viewer, compared, changes, baseline, failed, inconclusive, gate, left_app, privacy)
    if a.write_baseline:
        a.write_baseline.write_text(json.dumps({"sdk": sdk, "sdk_ref": a.sdk_ref, "viewer": viewer, "n": a.n,
                                                "apps": {k: {m: v for m, v in d.items() if m != "per_run"} for k, d in current.items()}}, indent=1))
    if gate and gate["promotable"]:
        try:
            results["promoted"] = promote({"dev/session-replay": sdk, "dev/session-replay-viewer": viewer}, out)
        except RuntimeError as error:
            results["promoted"] = {"error": str(error)}
        (out / "results.json").write_text(json.dumps(results, indent=1))
        with (out / "report.md").open("a") as report:
            report.write("\n## Promotion\n\n" + "".join(f"- {k}: {v}\n" for k, v in results["promoted"].items()))
        log(f"promoted: {results['promoted']}")
    log(f"report: {out / 'report.md'}")
    if failed:
        log(f"failed: {failed}")
    if privacy and privacy["failed"]:
        log(f"privacy failed: {privacy['failed']}")
    if a.fail_on_regression and regressed:
        sys.exit(3)
    if "error" in results.get("promoted", {}) or (gate and "error" in gate):
        sys.exit(6)
    sys.exit(2 if failed or (privacy and privacy["failed"]) else 0)


if __name__ == "__main__":
    main()
