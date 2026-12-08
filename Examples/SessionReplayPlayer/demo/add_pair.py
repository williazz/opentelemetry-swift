"""Put one before/after pair at the top of a demo site's data/holes.json, for h2h.html's pair view.

    add_pair.py <site dir> <app key> <before run dir> <after run dir> <before label> <after label> <title>

The site dir holds h2h.html, pair-view.js and replay-player.js from Examples/SessionReplayPlayer, and v1/: the
@otel-session-replay/core dist plus the element embed as v1/otel-session-replay.js. Serve it with
`npx -y http-server -p 8765 -c-1 --cors <site dir>` and open h2h.html?app=<app key>."""
import json
import os
import sys

from build_holes import build_run

site, app, before_dir, after_dir, before_label, after_label, title = sys.argv[1:8]
before = build_run(app, "before", before_dir, site, before_label)
after = build_run(app, "after", after_dir, site, after_label)
for run in (after, before):
    run["openAtMs"] = min(run["walks"]) if run["walks"] else round(run["videoStartEpochMs"])
path = os.path.join(site, "data", "holes.json")
entries = json.load(open(path)) if os.path.exists(path) else []
entries = [{"app": app, "title": title, "before": before, "after": after}] + [e for e in entries if e["app"] != app]
json.dump(entries, open(path, "w"), indent=1)
print([e["app"] for e in entries])
