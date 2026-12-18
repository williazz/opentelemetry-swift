import argparse
import time
from collections import Counter
from pathlib import Path

from collect import arguments, command, receive
from simulator import ID, SOURCE
from wire import batches


def smoke(sim, scenario, arm, root):
    root.mkdir(parents=True)
    with receive("127.0.0.1", 0, root) as base:
        args = arguments(arm, scenario, base)
        command("simctl", "launch", "--terminate-running-process", sim, ID, *args)
        time.sleep(70 if scenario == "tour" else 13)
        command("simctl", "terminate", sim, ID)
    records, requests = batches(root, {"arm": arm, "scenario": scenario})
    print(arm, scenario, Counter(r[:3] for r in records), flush=True)
    return records, requests


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("sim")
    parser.add_argument("out", type=Path)
    parser.add_argument("cells", nargs="+")
    options = parser.parse_args()
    command("simctl", "install", options.sim, SOURCE)
    for cell in options.cells:
        scenario, arm = cell.split(":")
        smoke(options.sim, scenario, arm, options.out / cell)
