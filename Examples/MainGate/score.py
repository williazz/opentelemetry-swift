import argparse
import json
from collections import Counter, defaultdict
from hashlib import sha256
from math import isfinite
from pathlib import Path
from random import Random
from statistics import median, quantiles
from xml.etree.ElementTree import ParseError

from google.protobuf.message import DecodeError

import truth
from contract import SPARSE, check
from plan import ARMS, BUDGET, SCENARIOS, schedule
from wire import batches, require

DATA_ERRORS = (
    OSError,
    EOFError,
    ParseError,
    DecodeError,
    ValueError,
    KeyError,
    TypeError,
    ArithmeticError,
    IndexError,
    AttributeError,
)


def evaluate(path, row):
    receipt = json.loads((path / "receipt.json").read_text())
    require(all(receipt[k] == v for k, v in row.items()), "wrong run")
    for name, digest in receipt["hashes"].items():
        require(
            Path(name).name == name and sha256((path / name).read_bytes()).hexdigest() == digest,
            f"missing or changed {name}",
        )
    require(set(receipt["hashes"]) == {p.name for p in path.iterdir()} - {"receipt.json"}, "file inventory")
    records, requests = batches(path, row)
    observed = truth.read(path, receipt, requests)
    if row["arm"] != "off":
        rules, sparse = check(records, row["scenario"], receipt["pid"], observed)
        spans = Counter(r[2] for r in records if r[0] == "span")
        for name in set(spans) | set(observed["spans"]):
            rules[f"R4 Span/{name}"] = spans[name] == observed["spans"][name]
    else:
        rules, sparse = {"R4 SDK off": observed["install"] and not records and not observed["spans"]}, {}
    return dict(
        row,
        build=(receipt["executable"], receipt["bundle"]),
        recording=receipt["hashes"]["os-signpost.xml.gz"],
        rules=rules,
        sparse=sparse,
        startup=observed["startup_s"],
        cost=observed.get("cost"),
    )


def effect(pairs):
    n = len(pairs)
    require(n >= 10 and all(isfinite(a) and isfinite(b) for a, b in pairs), "missing paired observations")
    rng = Random(63541)

    def delta(sample):
        a, b = zip(*sample)
        return median(a) - median(b)

    boot = [delta(rng.choices(pairs, k=n)) for _ in range(10000)]
    q = quantiles(boot, n=40, method="inclusive")
    a, b = zip(*pairs)
    return {"n": n, "arm": median(a), "reference": median(b), "delta": delta(pairs), "ci95": [q[0], q[-1]]}


def compare(runs, arm, reference, noise=None):
    rows = {(r["arm"], r["round"]): r["cost"] for r in runs if r["phase"] == "cost"}
    rounds = range(1, 31, 2 if arm == "aa" else 1)
    output = {}
    for name, limit in BUDGET.items():
        pairs = [(rows[arm, i][name], rows[reference, i][name]) for i in rounds]
        result = effect(pairs)
        lo, hi = result["ci95"]
        if arm == "aa":
            status = "pass" if max(abs(lo), abs(hi)) <= limit else "unresolved"
        elif noise[name]["status"] != "pass":
            status = "unresolved"
        else:
            status = "pass" if hi <= limit else "fail"
        output[name] = dict(result, limit=limit, status=status)
    return output


def fidelity(runs):
    rates = defaultdict(dict)
    sparse = defaultdict(dict)
    startup = {}
    status = {f"R{i}": "pass" for i in range(1, 5)}
    for scenario in SCENARIOS:
        group = [r for r in runs if r["phase"] == "fidelity" and r["scenario"] == scenario]
        keys = set().union(*(r["rules"] for r in group))
        events = {"/".join(key) for key in SPARSE}.union(*(r["sparse"] for r in group))
        for arm in ARMS:
            cells = [r for r in group if r["arm"] == arm]
            require(len(cells) == 10, "incomplete fidelity cell")
            if scenario == "startup":
                startup[arm] = [r["startup"] for r in cells]
            for key in sorted(keys):
                values = [r["rules"].get(key) for r in cells]
                rates[scenario + " " + key][arm] = {
                    "pass": values.count(True),
                    "fail": values.count(False),
                    "absent": values.count(None),
                }
                if False in values:
                    status[key[:2]] = "fail"
            for event in sorted(events):
                counts = [r["sparse"].get(event, 0) for r in cells]
                sparse[scenario + " " + event][arm] = {"runs": sum(c > 0 for c in counts), "counts": counts}
    return {"status": status, "rates": rates, "sparse": sparse, "delegate_to_scene_s": startup}


def verdict(root, mode):
    phases = ["pilot"] if mode == "pilot" else (["cost"] if mode == "aa" else ["cost", "fidelity"])
    expected = [row for phase in phases for row in schedule(phase)]
    if mode == "aa":
        expected = [r for r in expected if r["arm"] in ("manual", "aa") and r["round"] % 2]
    invalid, runs = {}, []
    if mode == "final" and root.is_dir():
        extra = {p.name for p in root.iterdir() if p.is_dir() and p.name.startswith(("fidelity-", "cost-"))}
        for name in extra - {r["id"] for r in expected}:
            invalid[name] = "unregistered row"
    for row in expected:
        try:
            runs.append(evaluate(root / row["id"], row))
        except DATA_ERRORS as exc:
            invalid[row["id"]] = f"{type(exc).__name__}: {str(exc)[:180]}"
    if invalid:
        return {"verdict": "invalid", "invalid": invalid, "valid_runs": len(runs), "expected": len(expected)}
    require(len({r["build"] for r in runs}) == 1, "mixed binaries or bundles")
    require(len({r["recording"] for r in runs}) == len(runs), "reused recording")
    failed = {
        r["id"]: [k for k, v in r["rules"].items() if not v] for r in runs if not all(r["rules"].values())
    }
    if mode == "pilot":
        return {"verdict": "fail" if failed else "pilot complete", "failures": failed}
    noise = compare(runs, "aa", "manual")
    if mode == "aa":
        return {
            "verdict": "calibrated",
            "aa": noise,
            "build": list(runs[0]["build"]),
            "failures": failed,
            "recordings": [r["recording"] for r in runs],
        }
    sealed = json.loads((root / "aa.json").read_text())
    require(sealed["aa"] == noise and sealed["build"] == list(runs[0]["build"]), "A/A missing or changed")
    require(
        sealed["recordings"]
        == [
            r["recording"]
            for r in runs
            if r["phase"] == "cost" and r["round"] % 2 and r["arm"] in ("aa", "manual")
        ],
        "A/A recording changed",
    )
    report = fidelity(runs)
    report.update(
        aa=noise,
        failures=failed,
        cost={},
        runs=len(runs),
        raw={r["id"]: r["cost"] for r in runs if r["phase"] == "cost"},
    )
    cost_runs = [r for r in runs if r["phase"] == "cost"]
    report["tour_checks"] = {}
    for key in sorted(set().union(*(r["rules"] for r in cost_runs))):
        if any(r["rules"].get(key) is False for r in cost_runs):
            report["status"][key[:2]] = "fail"
            report["tour_checks"][key] = {
                arm: dict(Counter(str(r["rules"].get(key)) for r in cost_runs if r["arm"] == arm))
                for arm in (*ARMS, "aa", "off")
            }
    for reference in ("manual", "off"):
        for arm in ARMS:
            if arm != reference:
                report["cost"][arm + "-" + reference] = compare(runs, arm, reference, noise)
    states = {v["status"] for pair in report["cost"].values() for v in pair.values()}
    report["status"]["R5"] = "fail" if "fail" in states else "unresolved" if "unresolved" in states else "pass"
    report["verdict"] = "fail" if failed else report["status"]["R5"]
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    parser.add_argument("mode", choices=("pilot", "aa", "final"))
    opts = parser.parse_args()
    try:
        result = verdict(opts.root, opts.mode)
    except DATA_ERRORS as error:
        result = {"verdict": "invalid", "reason": f"{type(error).__name__}: {str(error)[:180]}"}
    print(json.dumps(result, indent=2, allow_nan=False))
    raise SystemExit(int(result["verdict"] in ("invalid", "fail", "unresolved")))
