#!/bin/bash
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
#
# [SURVEY_FIRST=$'Hitches\nHTTP Traffic'] survey.sh <simulator udid> <HackerNewsDemo.app> [out dir]
# survey.sh --device <device udid> <bundle id> [out dir] [host ip]
# For each xctrace instrument: record the demo app (--launch), then list each table with its row
# count and the rows that name the app. On a device the app plays the `tour` scenario for 15 s
# against a throwaway HTTP server on the host, so network and frame instruments have work to see,
# and each trace is deleted once its tables are counted.
to() { perl -e 'alarm shift; exec @ARGV' "$@"; }
HERE=$(cd "$(dirname "$0")" && pwd)
DEVICE=
if [ "$1" = --device ]; then DEVICE=1; shift; fi
U=${1:?udid}
APP=${2:?path to HackerNewsDemo.app or, on a device, its bundle id}
OUT=${3:-$HOME/eval/survey}; mkdir -p "$OUT"; cd "$OUT"
HOST=${4:-localhost}
LIMIT=10s
ARGS=()
terminate() { xcrun simctl terminate $U io.opentelemetry.HackerNewsDemo >/dev/null 2>&1; }
if [ -n "$DEVICE" ]; then
  LIMIT=15s
  ARGS=(-INSTRUMENTS_EVAL tour -INSTRUMENTS_EVAL_SERVER "http://$HOST:4400" -OTEL_EXPORTER_OTLP_ENDPOINT "http://$HOST:4400")
  mkdir -p www
  python3 -m http.server 4400 --bind 0.0.0.0 --directory www > server.log 2>&1 &
  SERVER=$!
  trap 'kill $SERVER 2>/dev/null' EXIT
  terminate() {
    xcrun devicectl device info apps --device $U --bundle-id $APP -j apps.json >/dev/null 2>&1
    xcrun devicectl device info processes --device $U -j procs.json >/dev/null 2>&1
    for pid in $(python3 -c '
import json
apps = json.load(open("apps.json"))["result"]["apps"]
match = apps[0]["url"] if apps else "/HackerNewsDemo.app/"
for p in json.load(open("procs.json"))["result"]["runningProcesses"]:
    if match in p.get("executable", ""):
        print(p["processIdentifier"])'); do
      xcrun devicectl device process terminate --device $U --pid $pid >/dev/null 2>&1
    done
  }
fi
# SURVEY_FIRST: instruments (one per line) to record before the rest, in that order; with
# SURVEY_FIRST_ONLY set, only those.
{ printf '%s\n' "$SURVEY_FIRST" | sed '/^$/d'; [ -z "$SURVEY_FIRST_ONLY" ] && xcrun xctrace list instruments | sed '1d;/^$/d;/^==/d'; } | awk '!seen[$0]++' > instruments.txt
while IFS= read -r I; do
  n=$(echo "$I" | tr ' /()' '____')
  [ -f "$n.done" ] && continue
  terminate
  to 120 xcrun xctrace record --no-prompt --instrument "$I" --device $U --time-limit $LIMIT --output "$n.trace" --launch -- $APP "${ARGS[@]}" > "$n.log" 2>&1 < /dev/null
  echo "rc=$?" >> "$n.log"
  if [ -d "$n.trace" ]; then
    xcrun xctrace export --input "$n.trace" --toc > "$n.toc.xml" 2>/dev/null
    python3 - "$n" "$HERE/../score" <<'PY'
import sys,subprocess,tempfile,xml.etree.ElementTree as ET
n=sys.argv[1]
sys.path.insert(0,sys.argv[2])
import xctrace_tables as X
toc=ET.parse(n+".toc.xml").getroot()
out=[]
seen={}
for t in toc.iter("table"):
    s=t.get("schema")
    k=seen.get(s,0)+1; seen[s]=k
    xp='/trace-toc/run[@number="1"]/data/table[@schema="%s"][%d]'%(s,k)
    try:
        x=subprocess.run(["xcrun","xctrace","export","--input",n+".trace","--xpath",xp],capture_output=True,timeout=120).stdout
        with tempfile.NamedTemporaryFile(suffix=".xml") as f:
            f.write(x); f.flush()
            rows=X.load(f.name)
        app=sum(1 for r in rows if any("HackerNewsDemo" in (r.text(c) or "") for c in r))
        rows=len(rows)
    except Exception as e: rows,app=-1,-1
    out.append(f"{s}\t{rows}\t{app}")
open(n+".tables.tsv","w").write("\n".join(out)+"\n")
PY
    [ -n "$DEVICE" ] && rm -rf "$n.trace"
  fi
  touch "$n.done"; echo "$I done"
done < instruments.txt
