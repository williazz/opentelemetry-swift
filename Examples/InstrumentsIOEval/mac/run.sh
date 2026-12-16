#!/bin/bash
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
#
# run.sh --sim|--device <udid> <scenario> <out dir> [bundle id] [extra app args...]
#
# Records one run of IOProbe's <scenario> with the xctrace instruments that are its truth, then copies the app's
# Documents/spans.jsonl and Documents/run.json and exports the trace's tables into <out dir>. The trace itself is
# deleted unless KEEP_TRACE=1. Scenarios: coredata, net (device only), dyld, tour (IOEVAL_SECONDS, default 60).
set -u
to() { perl -e 'alarm shift; exec @ARGV' "$@"; }
KIND=${1:?--sim or --device}; U=${2:?udid}; SCENARIO=${3:?scenario}; OUT=${4:?out dir}
BUNDLE=${5:-io.opentelemetry.IOProbe}; shift 5 2>/dev/null || shift $#
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"
case $SCENARIO in
  coredata) INSTRUMENTS=("Data Fetches" "Data Saves"); LIMIT=20; TABLES="core-data-fetch core-data-save" ;;
  net) INSTRUMENTS=("Network Connections"); LIMIT=50; TABLES="network-connection-detected network-connection-update NetworkConnectionStats process-info" ;;
  dyld) INSTRUMENTS=("dyld Activity"); LIMIT=12; TABLES="dyld-activity-interval" ;;
  tour) INSTRUMENTS=("Hangs"); LIMIT=$(( ${IOEVAL_SECONDS:-60} + 15 )); TABLES="potential-hangs" ;;
  *) echo "unknown scenario $SCENARIO"; exit 2 ;;
esac
ARGS=()
for i in "${INSTRUMENTS[@]}"; do ARGS+=(--instrument "$i"); done
ARGS+=(--instrument os_signpost)
if [ "$KIND" = --sim ]; then
  xcrun simctl terminate "$U" "$BUNDLE" >/dev/null 2>&1
else
  xcrun devicectl device process terminate --device "$U" --pid "$(xcrun devicectl device info processes --device "$U" -j /dev/stdout 2>/dev/null | python3 -c '
import json,sys
try:
  d=json.load(sys.stdin)
  print(next(p["processIdentifier"] for p in d["result"]["runningProcesses"] if "/IOProbe.app/" in p.get("executable","")))
except Exception: print(0)')" >/dev/null 2>&1
fi
TRACE="$OUT/run.trace"
rm -rf "$TRACE"
to $(( LIMIT + 120 )) xcrun xctrace record --no-prompt "${ARGS[@]}" --device "$U" --time-limit "${LIMIT}s" \
  --output "$TRACE" --launch -- "$BUNDLE" -IOEVAL "$SCENARIO" "$@" > "$OUT/xctrace.log" 2>&1 < /dev/null
echo "rc=$?" >> "$OUT/xctrace.log"
for f in spans.jsonl run.json; do
  if [ "$KIND" = --sim ]; then
    cp "$(xcrun simctl get_app_container "$U" "$BUNDLE" data)/Documents/$f" "$OUT/$f" 2>/dev/null
  else
    xcrun devicectl device copy from --device "$U" --domain-type appDataContainer --domain-identifier "$BUNDLE" \
      --source "Documents/$f" --destination "$OUT/$f" >/dev/null 2>&1
  fi
done
python3 "$HERE/../score/export.py" "$TRACE" "$OUT" os-signpost $TABLES
[ "${KEEP_TRACE:-0}" = 1 ] || rm -rf "$TRACE"
ls "$OUT"
