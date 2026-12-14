#!/usr/bin/env python3
"""Writes a drive/run.py scenario that tours the coverage app's catalog.

    python3 eval/coverage/scenario.py catalog.json --tour UIKitControls,UIKitText --name cov-uikit-a --out scenario.json

catalog.json is the JSON after `COVERAGE_CATALOG ` that the app prints with COVERAGE_DUMP=1. The
first state of the first screen shows at launch; every later state is a tap on the Next tab, then
the state's gesture, if any. --tour must match the app's COVERAGE_TOUR, which the scenario passes
in launch_env.
"""
import argparse
import json

NEXT_X, NEXT_Y = 9, 478
LAUNCH_WAIT_S = 7.0
GESTURE_DELAY_S = 1.0


def screens(catalog, tour):
    out = []
    for family in catalog["families"]:
        for screen in family["screens"]:
            if not tour or family["name"] in tour or any(screen["id"].startswith(t) for t in tour):
                out.append(screen)
    return out


def build(catalog, tour, name, next_y=NEXT_Y):
    steps = []
    for i, screen in enumerate(screens(catalog, tour)):
        for j, state in enumerate(screen["states"]):
            label = f"{screen['id']}@{state['name']}"
            hold = float(state["hold"])
            gesture = state.get("gesture")
            if i == 0 and j == 0:
                steps.append({"name": label, "action": "wait", "screen": screen["id"], "wait": LAUNCH_WAIT_S + hold})
            else:
                steps.append({"name": label, "action": "tap", "x": NEXT_X, "y": next_y, "screen": screen["id"],
                              "wait": GESTURE_DELAY_S if gesture else hold})
            if gesture:
                g = {"name": f"{label}:gesture", "action": gesture["action"], "x": gesture["x"], "y": gesture["y"],
                     "screen": screen["id"], "wait": hold}
                if gesture["action"] == "swipe":
                    g["direction"] = gesture["direction"]
                if gesture["action"] == "type":
                    g["text"] = gesture["text"]
                if gesture["action"] == "long-press":
                    g["duration"] = int(gesture.get("seconds", 1.0) * 1000)
                steps.append(g)
    steps.append({"name": "tour complete", "action": "tap", "x": NEXT_X, "y": next_y, "screen": "done", "wait": 2})
    return {"name": name, "flush_wait": 10, "launch_env": [f"COVERAGE_TOUR={','.join(tour)}"] if tour else [], "steps": steps}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("catalog")
    p.add_argument("--tour", default="")
    p.add_argument("--name", required=True)
    p.add_argument("--out", required=True)
    a = p.parse_args()
    text = open(a.catalog).read()
    catalog = json.loads(text[text.index("{"):])
    tour = [t for t in a.tour.split(",") if t]
    scenario = build(catalog, tour, a.name)
    json.dump(scenario, open(a.out, "w"), indent=1)
    taps = sum(1 for s in scenario["steps"] if s["action"] != "wait")
    seconds = sum(s["wait"] for s in scenario["steps"])
    print(f"{len(scenario['steps'])} steps, {taps} device actions, {seconds:.0f} s of holds")


if __name__ == "__main__":
    main()
