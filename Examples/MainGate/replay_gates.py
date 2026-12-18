import csv
import json
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[2]
baseline = sys.argv[1] == "base"
work = TemporaryDirectory()


def scorer(path, before, after):
    ref = before if baseline else after
    target = Path(work.name) / ref
    target.mkdir()
    files = subprocess.check_output(
        ["git", "ls-tree", "-r", "--name-only", ref, str(Path(path).parent)], cwd=root, text=True
    )
    for file in files.splitlines():
        if file.endswith(".py"):
            (target / Path(file).name).write_bytes(
                subprocess.check_output(["git", "show", f"{ref}:{file}"], cwd=root)
            )
    return target / Path(path).name


dyld = scorer("Examples/InstrumentsIOEval/score/score.py", "cf228cea", "78fa7d7f")
jank = scorer("Examples/InstrumentsEval/score/jank_verdict.py", "dfeaf456", "1cec7b50")
sys.path.insert(0, str(jank.parent))
from signals import hitches_in


def verdict(name, passed, good=False, detail=""):
    print(name, "PASS" if passed else "FAIL", detail)
    assert passed == (baseline or good), name


def run(cmd):
    p = subprocess.run([sys.executable, *cmd], check=False, capture_output=True, text=True, timeout=30)
    assert not p.stderr, p.stderr
    return p.stdout


def check_dyld(tmp, case):
    dirs = []
    for i in range(10):
        d = tmp / str(i)
        d.mkdir()
        dirs.append(d)
        scenario = case if i == 9 else "healthy"
        launch = {
            "type": ["Launch Executable", None],
            "level": ["2", None],
            "start": ["100", None],
            "duration": ["100", None],
        }
        maps = [
            {
                "type": ["Map Image", None],
                "path": ["/IOProbe.app/" + str(n), None],
                "start": [str(110 + n), None],
            }
            for n in range(3)
        ]
        starts = [{"name": "app.start", "attributes": {"app.start.dyld.embedded_images": "3"}}]
        if scenario == "two starts":
            starts *= 2
        if scenario == "before launch":
            maps[-1]["start"] = ["99", None]
        if scenario == "launch end":
            maps[-1]["start"] = ["200", None]
        if scenario == "empty truth":
            maps = []
            starts[0]["attributes"]["app.start.dyld.embedded_images"] = "0"
        rows = [launch] + maps
        if scenario == "no launch":
            rows = maps
        if scenario == "duplicate launch":
            rows.append(launch)
        if scenario == "same run twice":
            dirs[-1] = dirs[0]
        if scenario == "repeated map":
            rows.append(maps[0])
        (d / "dyld-activity-interval.json").write_text(json.dumps(rows))
        (d / "spans.jsonl").write_text("".join(json.dumps(s) + "\n" for s in starts))
    out = run([dyld, "dyld", *dirs])
    summary = json.loads(out[out.index('{\n "summary"') :])["summary"]
    verdict("dyld " + case, summary["pass"], case in ("healthy", "repeated map"), summary)


def write(path, rows):
    with path.open("w") as f:
        w = csv.DictWriter(f, fieldnames=sorted(set().union(*(r.keys() for r in rows))))
        w.writeheader()
        w.writerows(rows)


def check_jank(tmp, case):
    n = 9 if case == "nine rounds" else 10
    args = [jank]
    for arm in ("base", "after", "aa"):
        d = tmp / arm
        d.mkdir()
        args.extend(["--" + arm, d])
        if arm != "aa":
            args.extend(["--runs-" + arm, d])
        pairs, metrics, runs = [], [], []
        for i in range(n):
            last = i == n - 1
            for scenario in ["tour-noreplay"] if arm == "aa" else ["jank", "tour-noreplay"]:
                k = i + (10 if arm == "base" and last and case == "unmatched" else 0)
                rid = f"r{k:02d}-{scenario}"
                info = {
                    "run_id": rid,
                    "round": k,
                    "seed": k,
                    "scenario": scenario,
                    "measured": 1,
                    "started_ns": 1,
                }
                runs.append(dict(info, ok=int(not (case == "failed run" and arm == "after" and last))))
                raw = d / rid
                raw.mkdir()
                (raw / "run.json").write_text(
                    json.dumps(dict(info, record_started_ns=1, record_ended_ns=28_000_000_001))
                )
                if not (case == "missing payload" and arm == "after" and last):
                    (raw / "server.jsonl").write_text(
                        ""
                        if case == "empty payload" and arm == "base" and last
                        else '{"kind":"otlp","bytes":900}\n'
                    )
                if scenario == "jank":
                    for phase in ["stall60", "commit", "static", "stall12"] + ["control"] * 4:
                        quiet = phase in ("control", "stall12")
                        row = dict(
                            info,
                            signal="jank",
                            window=phase,
                            o_events=int(not quiet),
                            o_missed_frames=0 if quiet else 10,
                            o_frames=0 if quiet else 10,
                            o_commit_hitches=10 if phase == "commit" else 0,
                            x_counted_misses=0 if quiet else 10,
                        )
                        if not quiet:
                            row.update(
                                o_fps=45,
                                x_fps=45,
                                o_commit_ms=10,
                                x_commit_ms=10,
                                o_refresh_hz=60,
                                x_refresh_hz=60,
                            )
                        if last and phase == "static":
                            if case == "missing phase":
                                continue
                            if case == "missing fps":
                                del row["o_fps"]
                        if last and phase == "control" and case == "missing controls":
                            continue
                        if last and phase == "static" and case == "duplicate phase":
                            pairs.append(row)
                        pairs.append(row)
                else:
                    duration = {"short window": 14.3, "at limit": 20.25}.get(case, 28)
                    main = 0.4 + (0.0405 if arm == "after" else 0)
                    if case == "equal share" and arm == "after":
                        duration, main = 35, 0.5
                    if case == "noisy aa" and arm == "aa":
                        duration = 14
                    for name, value in [
                        ("main_thread_cpu_s", main),
                        ("cpu_s", 1),
                        ("footprint_p50_mb", 70),
                        ("cpu_per_s", 0.04),
                        ("missed_frames", 0),
                        ("hangs", 0),
                    ]:
                        if name == "hangs" and last and case == "missing metric" and arm == "after":
                            continue
                        if name == "cpu_s" and last and case == "missing window" and arm == "base":
                            duration = ""
                        if name == "main_thread_cpu_s" and last and case == "missing aa metric" and arm == "aa":
                            continue
                        metrics.append(
                            dict(
                                info,
                                signal="overhead",
                                metric=name,
                                value=value,
                                window_s=duration if name == "cpu_s" else "",
                            )
                        )
        write(d / "runs.csv", runs)
        write(d / "pairs.csv", pairs)
        write(d / "metrics.csv", metrics)
    out = run(args)
    assert "VERDICT " in out, out
    if case == "noisy aa" and not baseline:
        assert "8 REPORTED" in out and "VERDICT UNRESOLVED" in out
    verdict(
        "jank " + case,
        "VERDICT PASS" in out,
        case in ("healthy", "equal share", "at limit"),
        " ".join(l for l in out.splitlines() if "FAIL" in l or l.startswith((" 8 ", "VERDICT "))),
    )


for case in [
    "healthy",
    "two starts",
    "before launch",
    "launch end",
    "empty truth",
    "no launch",
    "duplicate launch",
    "same run twice",
    "repeated map",
]:
    with TemporaryDirectory() as td:
        check_dyld(Path(td), case)
for updates in [[], [0.01], [-1, 2], [0.01, 0.02], [0.01, 0.04]]:
    result = hitches_in(updates, 0.01, 0, 1)
    print("hitches", updates, result)
    assert result == (
        (1, 2) if updates == [0.01, 0.04] else (0, 0) if baseline or updates == [0.01, 0.02] else (None, None)
    )
for case in [
    "healthy",
    "short window",
    "nine rounds",
    "unmatched",
    "missing payload",
    "empty payload",
    "missing phase",
    "missing controls",
    "duplicate phase",
    "missing fps",
    "missing metric",
    "missing window",
    "missing aa metric",
    "failed run",
    "noisy aa",
    "equal share",
    "at limit",
]:
    if baseline and case == "equal share":
        continue
    with TemporaryDirectory() as td:
        check_jank(Path(td), case)
