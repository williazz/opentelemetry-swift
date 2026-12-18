import shutil
import sys
from copy import deepcopy
from pathlib import Path
from tempfile import TemporaryDirectory

from contract import check
from plan import BUDGET, schedule
from score import compare, verdict
from wire import batches, require


def replay(path):
    row = {"arm": "launcher", "scenario": "tour"}
    records, _ = batches(path, row)
    marks = {}
    for _, _, name, resource, a, start, end in records:
        if name == "gate.step":
            marks["step" + str(a["gate.step"][1])] = start
        if name == "app.navigation.complete":
            marks[a["app.screen.name"][1]] = end
    marks["start"] = marks["step1"] - 1.05e9
    pid = resource["process.pid"][1]

    def score(items):
        rules, _ = check(items, "tour", pid, {"marks": marks, "install": True})
        return [k for k, ok in rules.items() if not ok]

    require(not score(records), "uncorrupted smoke capture failed")
    for name in [
        "app.start",
        "app.start.duration",
        "device.runloop",
        "device.activity",
        "gate.event",
        "gate.step",
        "gate.steps",
        "app.navigation.complete",
        "process.paging.faults",
    ]:
        damaged = [r for r in records if r[2] != name]
        require(any(name in reason for reason in score(damaged)), "undetected loss: " + name)
        print("rejected loss", name)
    for kind, value in [("int_value", 99), ("double_value", 1.0)]:
        damaged = deepcopy(records)
        next(r for r in damaged if r[2] == "gate.event")[4]["gate.step"] = (kind, value)
        require(score(damaged), "undetected value/type substitution")
        print("rejected substitution", kind, value)
    duplicate = next(r for r in records if r[2] == "app.start")
    require(score(records + [duplicate]), "duplicate launch")
    changed = deepcopy(records)
    changed[0][3]["service.name"] = ("string_value", "Other")
    require(score(changed), "resource drift")
    with TemporaryDirectory() as directory:
        root = Path(directory)
        missing = verdict(root, "final")
        require(missing["verdict"] == "invalid" and len(missing["invalid"]) == 285, "missing cells")
        shutil.copytree(path, root / "capture")
        (root / "capture" / "0.pb").unlink()
        try:
            batches(root / "capture", row)
        except FileNotFoundError:
            print("rejected missing batch, missing study, duplicate launch and resource drift")
        else:
            raise ValueError("missing batch")
    runs = [dict(r, cost=dict.fromkeys(BUDGET, 0)) for r in schedule("cost")]
    for run in runs:
        if run["arm"] == "launcher":
            run["cost"]["main_pp"] = 100 * 0.0405 / 14.3
            run["cost"]["gaps"] = 2
        if run["arm"] == "aa":
            run["cost"]["gaps"] = 1
    noise = compare(runs, "aa", "manual")
    result = compare(runs, "launcher", "manual", noise)
    require(
        result["main_pp"]["status"] == "fail"
        and result["gaps"]["status"] == "unresolved"
        and result["cores"]["status"] == "pass",
        "overhead calibration",
    )
    print("rejected +0.2832 pp; noisy A/A unresolved; matched CPU passes")


if __name__ == "__main__":
    replay(Path(sys.argv[1]))
