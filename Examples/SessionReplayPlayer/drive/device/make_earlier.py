#!/usr/bin/env python3
"""Lays out real-device tours as an earlier run_eval.py out dir so `run_eval.py --rescore` scores them like a nightly.
usage: make_earlier.py <flat-runs-dir> <earlier-out> <run-id>... (run ids start with kc/wk/bw)"""
import json, os, shutil, sys
src, out, ids = sys.argv[1], sys.argv[2], sys.argv[3:]
SDK = "ce5b13002430fd592e3ad956a92f5f7357ffed52"
slug = {"kc": "kotlinconf", "wk": "wikipedia", "bw": "bluewallet"}
runs = {}
for rid in ids:
    s = slug[rid[:2]]
    dst = os.path.join(out, "runs", s, rid)
    if not os.path.exists(dst):
        shutil.copytree(os.path.join(src, rid), dst, ignore=shutil.ignore_patterns("activity.trace", "mjrec-*", "expect.png"))
    runs.setdefault(s, []).append(rid)
state = {"sdk": SDK, "sdk_ref": SDK, "sdk_refname": "main@ce5b1300 (real device)", "sdk_traced": SDK, "stamp": "real",
         "builds": {s: f"device-{s}" for s in runs}, "tours": {s: True for s in runs}, "runs": runs}
json.dump(state, open(os.path.join(out, "state.json"), "w"), indent=1)
print(json.dumps(runs))
