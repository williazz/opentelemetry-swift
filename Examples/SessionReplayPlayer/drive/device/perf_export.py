#!/usr/bin/env python3
"""activity.trace (xctrace Activity Monitor) -> perf.jsonl in `revyl device perf --json`'s shape, for one process.
usage: perf_export.py <run_dir> <process-name>"""
import datetime, json, os, subprocess, sys, xml.etree.ElementTree as ET

run_dir, name = sys.argv[1], sys.argv[2]
trace = os.path.join(run_dir, "activity.trace")
toc = ET.fromstring(subprocess.run(["xcrun", "xctrace", "export", "--input", trace, "--toc"], capture_output=True, text=True, check=True).stdout)
start = toc.find(".//summary/start-date").text
t0 = datetime.datetime.fromisoformat(start.replace("Z", "+00:00")).timestamp()
xml = subprocess.run(["xcrun", "xctrace", "export", "--input", trace, "--xpath",
                      '/trace-toc/run[@number="1"]/data/table[@schema="activity-monitor-process-live"]'],
                     capture_output=True, text=True, check=True).stdout
root = ET.fromstring(xml)
cols = [c.find("mnemonic").text for c in root.iter("col")]
ids = {}
def resolve(e):
    if "ref" in e.attrib:
        return ids[e.attrib["ref"]]
    if "id" in e.attrib:
        ids[e.attrib["id"]] = e
    for child in e:
        resolve(child)
    return e
items = []
for row in root.iter("row"):
    values = dict(zip(cols, [resolve(e) for e in row]))
    proc = values.get("process")
    label = proc.attrib.get("fmt", "") if proc is not None else ""
    if not label.startswith(name + " ("):
        continue
    t = t0 + int(values["start"].text) / 1e9
    cpu = float(values["cpu-percent"].text) if values.get("cpu-percent") is not None and values["cpu-percent"].text else None
    mem = values.get("memory-physical-footprint")
    items.append({"timestamp": round(t, 3), "cpu": {"app_percent": cpu}, "memory": {"footprint_bytes": int(mem.text) if mem is not None and mem.text else None}})
with open(os.path.join(run_dir, "perf.jsonl"), "w") as f:
    for item in items:
        f.write(json.dumps({"items": [item]}) + "\n")
print(json.dumps({"samples": len(items)}))
