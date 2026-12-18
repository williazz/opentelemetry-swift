"""Authored local release-v3 controls. Run the original v1 and v2 runners separately."""

import argparse
import json
import os
import subprocess
import tempfile
from pathlib import Path

import privacy_leaks as scanner
from release_v2 import ReleaseV2
from release_v2_controls import ABSENT, GATE, HOSTS, PASS, controls_slots, export, meta, node, raw_cases, record, snap, web
from release_v3 import ReleaseV3

# Each row: named fixture, actual CSS, planted word, v2 verdict, v3 verdict.
NESTED = [
    ("is", "a:is(:hover){}", "hover", GATE, PASS),
    ("where", "a:where(:hover){}", "hover", GATE, PASS),
    ("not", "a:not(:hover){}", "hover", GATE, PASS),
    ("has", "a:has(> b:hover){}", "hover", GATE, PASS),
    ("has_sibling_list", "a:has(+ b:hover,~ c:hover){}", "hover", GATE, PASS),
    ("multi_level", "a:is(b:not(:where(:hover)),c:has(> d:hover)){}", "hover", GATE, PASS),
    ("inside_media", "@media screen{a:is(:active){color:red}}", "active", GATE, PASS),
    ("multiple_compounds", "a:not(.garden > [title]:focus){}", "focus", GATE, PASS),
    ("top_and_nested", "a:hover:not(:hover){}", "hover", GATE, PASS),
    ("top_element", "a:is(:hover)::before{}", "before", PASS, PASS),
    ("function_name", "a:where(:hover){}", "where", GATE, GATE),
    ("unknown_pseudo", "a:is(:orchard){}", "orchard", GATE, GATE),
    ("class", "a:is(.hover){}", "hover", GATE, GATE),
    ("id", "a:where(#hover){}", "hover", GATE, GATE),
    ("type", "a:has(> hover){}", "hover", GATE, GATE),
    ("attribute_name", "a:not([hover]){}", "hover", GATE, GATE),
    ("attribute_string", 'a:is([title=":hover"]){}', "hover", GATE, GATE),
    ("attribute_ident", "a:where([title=hover]){}", "hover", GATE, GATE),
    ("no_nested_data_prefix", "a:is([data-p1-2-0]){}", "data", GATE, GATE),
    ("mixed_class", "a:where(.hover:hover){}", "hover", GATE, GATE),
    ("mixed_branches", "a:is(:hover, .hover){}", "hover", GATE, GATE),
    ("mixed_id", "a:has(#hover:hover){}", "hover", GATE, GATE),
    ("mixed_attr", 'a:not(:hover,[title="hover"]){}', "hover", GATE, GATE),
    ("mixed_declaration", "a:is(:hover){font-family:hover}", "hover", GATE, GATE),
    ("mixed_string", 'a:is(:hover){content:"hover"}', "hover", GATE, GATE),
    ("mixed_comment", "a:is(:hover){color:red/* hover */}", "hover", GATE, GATE),
    ("mixed_rules", "a:is(:hover){}.hover{}", "hover", GATE, GATE),
    ("arbitrary_function", "a:lang(:hover){}", "hover", GATE, GATE),
    ("nonselector_nested", "a:is(:lang(:hover)){}", "hover", GATE, GATE),
    ("nonselector_parent", "a:lang(:is(:hover)){}", "hover", GATE, GATE),
    ("declaration_function", "a{color:is(:hover)}", "hover", GATE, GATE),
    ("parse_recovery", "a:is(:hover,!!){}", "hover", GATE, GATE),
    ("recover_initial", "a:where(!!,:hover){}", "hover", GATE, GATE),
    ("recover_has", "a:has(> b:hover, >){}", "hover", GATE, GATE),
    ("recover_grandchild", "a:is(:not(:where(:hover,!!))){}", "hover", GATE, GATE),
    ("recover_sibling_function", "a:is(:hover):where(!!){}", "hover", GATE, GATE),
    ("ignored_attr_tail", 'a:is(:hover,[x="y" i extra]){}', "hover", GATE, GATE),
    ("unknown_pseudo_branch", "a:is(:hover,:orchard){}", "hover", GATE, GATE),
    ("empty_branch", "a:is(:hover,){}", "hover", GATE, GATE),
    ("empty_function", "a:where(:hover):is(){}", "hover", GATE, GATE),
    ("nested_has", "a:has(:not(:has(:hover))){}", "hover", GATE, GATE),
    ("discarded_element", "a:is(:hover,::before){}", "hover", GATE, GATE),
    ("element_as_nested", "a:not(:before){}", "before", GATE, GATE),
    ("relative_outside_has", "a:is(> b:hover){}", "hover", GATE, GATE),
    ("invalid_outer", "!a:where(:hover){}", "hover", GATE, GATE),
    ("unknown_parent", "a:orchard:is(:hover){}", "hover", GATE, GATE),
    ("unterminated", "a:is(:hover", "hover", GATE, GATE),
    ("wrong_position", "a:is(':hover'){}", "hover", GATE, GATE),
]


def detect(policy, logs, word):
    _, strings = scanner.read_records(logs, policy=policy)
    leaks = scanner.find_leaks({word}, strings, policy=policy)
    return (GATE if leaks[0]["gating_kinds"] else PASS) if leaks else ABSENT


def sheet(css):
    return web(snap(node("style", {"_cssText": css})))


def run(root):
    logs = root / "logs.jsonl"
    for name, css, word, old, new in NESTED:
        export(logs, sheet(css))
        for policy, expected in [(ReleaseV2(HOSTS), old), (ReleaseV3(HOSTS), new)]:
            yield f"{policy.gate_version}/{name}", detect(policy, logs, word) == expected

    existing = [(name, word, expected, web(*events), []) for name, word, expected, events in controls_slots()]
    for name, word, expected, records, attrs in [*existing, *raw_cases()]:
        export(logs, records, attrs)
        yield "v3-slot/" + name, detect(ReleaseV3(HOSTS), logs, word) == expected
    chunks = web(meta("https://orchard.example/"), chunk_at="orchard")
    for name, records in [("missing_chunk", chunks[:1]), ("duplicate_chunk", chunks + chunks[:1])]:
        export(logs, records)
        try:
            scanner.read_records(logs, policy=ReleaseV3(HOSTS))
        except ValueError:
            yield "v3-slot/" + name, True
        else:
            yield "v3-slot/" + name, False

    (root / "run.json").write_text(json.dumps({"run_id": "nested", "masking": "default"}))
    subprocess.run(["ffmpeg", "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i", "color=c=white:s=440x956:r=4:d=3",
                    "-vf", "drawtext=text=hover:fontcolor=black:fontsize=52:x=35:y=320", "-pix_fmt", "yuv420p",
                    str(root / "recording.mp4")], check=True, timeout=60)
    for label, css in [("only_pseudo", "a:not(:hover){}"), ("mixed", "a:not(.hover:hover){}")]:
        export(logs, [record("snapshot", {"vp": [440, 956]}), *sheet(css)])
        for version in ("v2", "v3"):
            result = scanner.check(root, 54, 2, [], 1, **{f"release_{version}_hosts": HOSTS})
            gates = version == "v2" or label == "mixed"
            yield version + "-ocr/" + label, (
                result["gate_version"] == f"release-{version}" and result["passed"] != gates
                and result["ground_truth"]["recording_samples"] >= 2 and {x["word"] for x in result["leaks"]} == {"hover"}
                and result["gating_leaks"] == int(gates) and result["report_only_leaks"] == int(not gates))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--private-scratch", type=Path, required=True)
    args = parser.parse_args()
    os.umask(0o077)
    passed = True
    with tempfile.TemporaryDirectory(dir=args.private_scratch) as scratch:
        for label, ok in run(Path(scratch)):
            print(json.dumps({"case": label, "controls_pass": ok}), flush=True)
            passed &= ok
    raise SystemExit(0 if passed else 1)
