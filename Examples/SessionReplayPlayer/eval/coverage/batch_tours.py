#!/usr/bin/env python3
"""Runs coverage tours on Revyl in parallel, then gathers each run's logs from the receiver.

    python3 eval/coverage/batch_tours.py --build <build version id> --catalog catalog.json \
        --tour uikit-a=UIKitText,UIKitControls --tour swiftui-a=SwiftUIText \
        --cell content=3 --cell private=3 --seed 49686 --endpoint https://<receiver> \
        --receiver-dir ~/recv --out runs/screen

Each tour gets its own scenario (scenario.py) and drive/batch.py process with run ids
`<tour>-<nn>`, arms `content` (run.py arm `replay`: text unmasked, images captured) and `private`
(run.py arm `private`: default privacy). Tours run at once; batch.py interleaves arms within a tour
in an order shuffled by the seed plus the tour's index. --define replaces the two default arms, for
comparing builds (`--define base=<build>,replay --define new=<build>,replay`). --only limits a tour to screen-id prefixes
(for confirmation runs).
"""
import argparse
import json
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import scenario as scen  # noqa: E402


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--build", help="build for the default content and private arms")
    p.add_argument("--define", action="append", default=[], help="ARM=BUILD_ID,RUN_ARM: arms other than content and private")
    p.add_argument("--catalog", required=True)
    p.add_argument("--tour", action="append", required=True, help="NAME=Family,Family or NAME=screen.prefix,...")
    p.add_argument("--cell", action="append", required=True)
    p.add_argument("--seed", type=int, required=True)
    p.add_argument("--endpoint", required=True)
    p.add_argument("--receiver-dir", required=True)
    p.add_argument("--out", required=True)
    p.add_argument("--workers", type=int, default=2, help="concurrent runs per tour")
    p.add_argument("--resume", action="store_true")
    a = p.parse_args()
    text = open(a.catalog).read()
    catalog = json.loads(text[text.index("{"):])
    out = Path(a.out).expanduser()
    out.mkdir(parents=True, exist_ok=True)

    def run_tour(item):
        index, spec = item
        name, members = spec.split("=", 1)
        tour = [m for m in members.split(",") if m]
        scenario = scen.build(catalog, tour, f"coverage-{name}")
        path = out / f"scenario-{name}.json"
        path.write_text(json.dumps(scenario, indent=1))
        cmd = [sys.executable, str(HERE.parent.parent / "drive" / "batch.py"), "--endpoint", a.endpoint,
               "--out", str(out / name), "--scenario", str(path), "--seed", str(a.seed + index), "--prefix", f"{name}-",
               "--workers", str(a.workers)]
        defines = a.define or [f"content={a.build},replay", f"private={a.build},private"]
        for spec in defines:
            cmd += ["--define", spec]
        for cell in a.cell:
            cmd += ["--cell", cell]
        if a.resume:
            cmd.append("--resume")
        log = open(out / f"batch-{name}.log", "a")
        code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT).returncode
        gathered = 0
        for run_dir in sorted((out / name).iterdir()):
            src = Path(a.receiver_dir).expanduser() / run_dir.name
            if run_dir.is_dir() and src.is_dir():
                for f in ("logs.jsonl", "requests.jsonl"):
                    if (src / f).exists():
                        shutil.copy(src / f, run_dir / f)
                gathered += 1
        return name, code, gathered

    with ThreadPoolExecutor(len(a.tour)) as ex:
        for name, code, gathered in ex.map(run_tour, enumerate(a.tour)):
            print(f"{name}: batch exit {code}, {gathered} runs gathered")


if __name__ == "__main__":
    main()
