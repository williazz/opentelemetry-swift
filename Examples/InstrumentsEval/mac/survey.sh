#!/bin/bash
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
#
# survey.sh <simulator udid> <HackerNewsDemo.app> [out dir]
# For each xctrace instrument: record the demo app for 10 s on the simulator (--launch), then list each table with its row count.
to() { perl -e 'alarm shift; exec @ARGV' "$@"; }
U=${1:?simulator udid}
APP=${2:?path to HackerNewsDemo.app}
OUT=${3:-$HOME/eval/survey}; mkdir -p $OUT; cd $OUT
xcrun xctrace list instruments | sed '1d;/^$/d;/^==/d' > instruments.txt
while IFS= read -r I; do
  n=$(echo "$I" | tr ' /()' '____')
  [ -f "$n.done" ] && continue
  xcrun simctl terminate $U io.opentelemetry.HackerNewsDemo >/dev/null 2>&1
  to 90 xcrun xctrace record --no-prompt --instrument "$I" --device $U --time-limit 10s --output "$n.trace" --launch -- $APP > "$n.log" 2>&1
  echo "rc=$?" >> "$n.log"
  if [ -d "$n.trace" ]; then
    xcrun xctrace export --input "$n.trace" --toc > "$n.toc.xml" 2>/dev/null
    python3 - "$n" <<'PY'
import sys,subprocess,re,xml.etree.ElementTree as ET
n=sys.argv[1]
toc=ET.parse(n+".toc.xml").getroot()
out=[]
for i,t in enumerate(toc.iter("table")):
    s=t.get("schema")
    attrs=" ".join(f'[@{k}="{v}"]' for k,v in t.attrib.items() if k=="schema")
    xp='/trace-toc/run[@number="1"]/data/table[@schema="%s"]'%s
    try:
        x=subprocess.run(["xcrun","xctrace","export","--input",n+".trace","--xpath",xp],capture_output=True,text=True,timeout=120).stdout
        rows=x.count("<row")
    except Exception as e: rows=-1
    out.append(f"{s}\t{rows}")
open(n+".tables.tsv","w").write("\n".join(out)+"\n")
PY
  fi
  touch "$n.done"; echo "$I done"
done < instruments.txt
