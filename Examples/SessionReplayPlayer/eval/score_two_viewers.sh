#!/bin/bash
# score_two_viewers.sh <run_dir> <before_embed_dir> <after_embed_dir>
# Scores one run's live frames under two viewer embeds: writes eval/motion-frames-before.json and
# eval/motion-frames-after.json (plus .csv). Runs score_run first if the run has no ok summary.
# BEFORE_ARGS and AFTER_ARGS add live_frames.mjs options to one side, such as AFTER_ARGS="--assets <store>".
set -eu
R=$(cd "$1" && pwd); BEFORE=$(cd "$2" && pwd); AFTER=$(cd "$3" && pwd)
HERE=$(cd "$(dirname "$0")/.." && pwd); PY=${PYTHON:-python3}
export OMP_THREAD_LIMIT=1
cd "$HERE"
grep -q '"status": "ok"' "$R/eval/summary.json" 2>/dev/null || $PY eval/score_run.py "$R" --workers 1
for arm in before after; do
  [ -f "$R/eval/motion-frames-$arm.json" ] && continue
  embed=$BEFORE; extra=${BEFORE_ARGS:-}
  [ $arm = after ] && embed=$AFTER && extra=${AFTER_ARGS:-}
  frames="$R/eval/cache/live-frames-30-$arm"
  [ -f "$frames/frames.json" ] || node eval/live_frames.mjs "$R" --embed "$embed" --fps 30 --out "$frames" $extra
  $PY eval/motion_score.py "$R" --viewer frames --frames-dir "$frames"
  mv "$R/eval/motion-frames.json" "$R/eval/motion-frames-$arm.json"
  mv "$R/eval/motion-frames.csv" "$R/eval/motion-frames-$arm.csv"
  rm -rf "$frames"
done
