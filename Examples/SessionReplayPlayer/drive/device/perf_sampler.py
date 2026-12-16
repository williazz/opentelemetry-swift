#!/usr/bin/env python3
"""Records xctrace's Activity Monitor on the phone until SIGINT; perf_export.py turns it into perf.jsonl."""
import os, signal, subprocess, sys, time
udid, bundle_id, out = sys.argv[1:4]
trace = os.path.join(os.path.dirname(out), "activity.trace")
proc = subprocess.Popen(["xcrun", "xctrace", "record", "--device", udid, "--template", "Activity Monitor", "--all-processes",
                         "--output", trace, "--no-prompt"], stdout=sys.stderr, stderr=sys.stderr)
stop = {"now": False}
signal.signal(signal.SIGINT, lambda *_: stop.update(now=True))
while not stop["now"] and proc.poll() is None:
    time.sleep(0.2)
if proc.poll() is None:
    proc.send_signal(signal.SIGINT)
    try:
        proc.wait(timeout=50)
    except subprocess.TimeoutExpired:
        proc.kill()
open(out, "a").close()
