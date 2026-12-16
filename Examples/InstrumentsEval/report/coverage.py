#!/usr/bin/env python3
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Coverage matrix: every xctrace 27.2 instrument, plus crash and app lifecycle, against the fork's instrumentations.

  report/coverage.py [resolved.json] > coverage.csv
"""
import csv, os, sys

survey = {}
for line in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "simulator-survey.tsv")):
    name, tables, nonempty, rows, err = (line.rstrip("\n").split("\t") + [""] * 5)[:5]
    survey[name] = (int(tables.split("=")[1]), int(nonempty.split("=")[1]), err.strip())

def sim(instrument):
    key = instrument.replace(" ", "_").replace("/", "_").replace("(", "_").replace(")", "_")
    if instrument == "Time Profiler":
        return "records (used as truth)"
    t, n, err = survey.get(key, (0, 0, "not surveyed"))
    if err:
        return "refuses: " + err.split("Error] ")[-1].rstrip(".")[:70]
    if n <= 2:
        return "records, no app rows"
    return "records"

# instrument -> (what it measures, our counterpart, module, status, planned, measured in scenario)
M = [
 ("Hangs", "main-thread hangs >= 250 ms (potential-hangs, hang-risks)", "device.hang span (+ stack), device.anr log", "AppHang", "MEASURED:hang", "", "hang, anr"),
 ("Time Profiler", "CPU samples with stacks, per thread", "process.cpu.* attributes on spans/logs; one main-thread stack per hang", "Vitals, AppHang", "MEASURED:cpu", "", "cpu"),
 ("Sampler", "user-space time samples with stacks", "one main-thread stack per hang", "AppHang", "partial", "", ""),
 ("Points of Interest", "app os_signpost intervals in .pointsOfInterest", "SignPostIntegration writes every span as a POI interval (OTel to Instruments, not the reverse)", "SignPostIntegration", "MEASURED:signpost", "", "signpost, all"),
 ("os_signpost", "every os_signpost interval and event", "none: app signposts are not turned into spans", "-", "missing", "", ""),
 ("os_log", "unified log messages", "none: os_log/Logger messages are not bridged to OTel logs", "-", "missing", "", ""),
 ("stdout/stderr", "process stdout and stderr", "none", "-", "missing", "", ""),
 ("HTTP Traffic", "HTTP transactions (URL, status, bytes, timing)", "HTTP <METHOD> client spans", "URLSessionInstrumentation", "MEASURED:http", "", "network (truth: fault server)"),
 ("Network Connections", "socket connections, bytes per interface", "network.connection.* attributes (type only)", "NetworkStatus", "partial", "", ""),
 ("Core Animation Commits", "CA transaction commits", "app.screen.time_to_first_draw ends at the first frame after navigation", "ScreenInstrumentation", "MEASURED:navigation", "", "nav"),
 ("Core Animation Activity", "layer and context activity", "none", "-", "missing", "", ""),
 ("Core Animation Server", "render server intervals", "none", "-", "missing", "", ""),
 ("Core Animation FPS", "frame rate", "device.jitter (main-thread busy rate, not frames)", "AppHang", "MEASURED:jitter", "", "jitter"),
 ("Hitches", "frames presented late, hitch duration", "device.jitter (busy rate over 1 s, no hitch count or duration)", "AppHang", "MEASURED:jitter", "", "jitter (truth: UpdateSequence)"),
 ("Frame Lifetimes", "per-frame pipeline stages", "none", "-", "missing", "", ""),
 ("Display", "display and GPU frame submission", "none", "-", "missing", "", ""),
 ("Run Loops", "run-loop iterations and their duration", "AppHang observes run-loop passes but exports only hangs", "AppHang", "partial", "", ""),
 ("System Load", "CPU load per core, thread states", "process.cpu.utilization (process only)", "Vitals", "partial", "#1350 (CPU pressure)", ""),
 ("Activity Monitor", "process CPU, memory, threads, ports", "process.cpu.*, process.memory.usage", "Vitals", "partial", "#1350", ""),
 ("CPU Counters", "hardware performance counters", "none", "-", "missing", "", ""),
 ("CPU Profiler", "cycle-accurate CPU profile", "none", "-", "missing", "", ""),
 ("Processor Trace", "instruction trace", "none", "-", "missing", "", ""),
 ("Thread Activity", "thread states and transitions", "thread.id, thread.is_main attributes only", "Vitals", "missing", "", ""),
 ("System Call Trace", "syscalls with duration", "none", "-", "missing", "", ""),
 ("Allocations", "heap allocations by stack", "none (footprint only)", "-", "missing", "", ""),
 ("Leaks", "leaked memory", "none", "-", "missing", "", ""),
 ("VM Tracker", "virtual memory regions, dirty/resident size", "process.memory.usage (phys_footprint)", "Vitals", "MEASURED:memory", "#1350 (memory pressure)", "memory (truth: footprint)"),
 ("Virtual Memory Trace", "page faults, VM operations", "none", "-", "missing", "", ""),
 ("Disk I/O Latency", "disk I/O latency", "none", "-", "missing", "", ""),
 ("Disk Usage", "bytes read and written", "MetricKit disk_write_exception diagnostic (device only, daily)", "MetricKitInstrumentation", "partial", "", ""),
 ("Filesystem Activity", "file system calls", "none", "-", "missing", "", ""),
 ("Filesystem Suggestions", "file system anti-patterns", "none", "-", "missing", "", ""),
 ("dyld Activity", "dynamic loader work at launch", "app.start.pre_init phase (process start to main)", "MincoreLaunchInstrumentation", "partial", "", ""),
 ("GCD Performance", "dispatch queue work", "none", "-", "missing", "", ""),
 ("Swift Tasks", "Swift Concurrency tasks", "none", "-", "missing", "", ""),
 ("Swift Actors", "actor queues", "none", "-", "missing", "", ""),
 ("Swift Executors", "executor activity", "none", "-", "missing", "", ""),
 ("SwiftUI", "SwiftUI updates and causes", "none (screen names only)", "-", "missing", "", ""),
 ("View Body (Legacy)", "SwiftUI body evaluations", "none", "-", "missing", "", ""),
 ("View Properties (Legacy)", "SwiftUI property changes", "none", "-", "missing", "", ""),
 ("Thermal State", "device thermal state", "none", "-", "missing", "not planned (#1350 names memory, CPU, low battery)", "all (simulator: Nominal only)"),
 ("Power Profiler", "CPU, GPU, display, network power", "hw.battery.charge attribute", "Vitals", "partial", "#1350 (low battery)", ""),
 ("Location Energy Model", "location energy", "none", "-", "missing", "", ""),
 ("Data Faults", "Core Data faults", "none", "-", "missing", "", ""),
 ("Data Fetches", "Core Data fetches", "none", "-", "missing", "", ""),
 ("Data Saves", "Core Data saves", "none", "-", "missing", "", ""),
 ("Core ML", "Core ML model loads and predictions", "none", "-", "missing", "", ""),
 ("Core AI", "Core AI inference", "none", "-", "missing", "", ""),
 ("Neural Engine", "ANE activity", "none", "-", "missing", "", ""),
 ("Foundation Models", "on-device LLM sessions", "none", "-", "missing", "", ""),
 ("GPU", "GPU work", "none", "-", "missing", "", ""),
 ("Metal Application", "Metal API use", "none", "-", "missing", "", ""),
 ("Metal GPU Counters", "GPU counters", "none", "-", "missing", "", ""),
 ("Metal Performance Overview", "Metal performance", "none", "-", "missing", "", ""),
 ("Metal Resource Events", "Metal resources", "none", "-", "missing", "", ""),
 ("Advanced Graphics Statistics", "GPU statistics", "none", "-", "missing", "", ""),
 ("Audio Client", "audio client I/O", "none", "-", "missing", "", ""),
 ("Audio Server", "audio server", "none", "-", "missing", "", ""),
 ("Audio Statistics", "audio glitches", "none", "-", "missing", "", ""),
 ("SceneKit Application", "SceneKit frames", "none", "-", "n/a", "", ""),
 ("RealityKit Frames", "RealityKit frames", "none", "-", "n/a", "", ""),
 ("RealityKit Metrics", "RealityKit metrics", "none", "-", "n/a", "", ""),
 ("Foveated Streaming Statistics", "visionOS foveated streaming", "none", "-", "n/a", "", ""),
 ("App Launch (template)", "launch phases, first frame (life-cycle-period; app_launch_measurement signposts)", "app.start span (+ pre_init, app_init, scene_setup, render), app.resume", "MincoreLaunchInstrumentation", "MEASURED:launch", "", "launch-cold, launch-warm, bgfg"),
 ("(no instrument) crash report", "the system's .ips crash report", "device.crash log (KSCrash), MetricKit crash diagnostic", "Crash (KSCrash)", "MEASURED:crash", "#1351 (durable export)", "crash"),
 ("(no instrument) memory warning", "didReceiveMemoryWarning", "none", "-", "missing", "#1350 (memory pressure)", "memory"),
 ("(no instrument) app backgrounding", "life-cycle transitions", "app.resume on foreground; nothing on background", "MincoreLaunchInstrumentation", "MEASURED:background", "", "bgfg"),
 ("(no instrument) web views", "WKWebView content", "placeholder rect in session replay", "SessionReplay", "partial", "REV-7115", ""),
]

def rows(resolve):
    for instrument, measures, ours, module, status, planned, scenario in M:
        avail = "n/a" if instrument.startswith("(") else ("template" if "template" in instrument else sim(instrument))
        if instrument.startswith("App Launch"):
            avail = "life-cycle-period empty; app_launch_measurement signposts with --all-processes (used as truth)"
        if status.startswith("MEASURED:"):
            status = resolve(status.split(":")[1])
        yield {"instrument": instrument, "measures": measures, "simulator": avail, "otel counterpart": ours,
               "module": module, "status": status, "planned": planned, "scenario": scenario}

if __name__ == "__main__":
    import json
    resolved = json.load(open(sys.argv[1])) if len(sys.argv) > 1 else {}
    out = list(rows(lambda key: resolved.get(key, "measured:" + key)))
    w = csv.DictWriter(sys.stdout, fieldnames=list(out[0].keys())); w.writeheader(); w.writerows(out)
