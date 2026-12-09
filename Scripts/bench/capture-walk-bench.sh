#!/bin/bash
# Builds each SDK revision with the capture-walk benchmark, then times base and fix alternately.
# Usage: capture-walk-bench.sh <repo> <work> <bench-swift> <alternations> <name>:<base-sha>:<fix-sha>...
set -euo pipefail

REPO=$(cd "$1" && pwd)
mkdir -p "$2/logs"
WORK=$(cd "$2" && pwd)
BENCH_SWIFT=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
ALTERNATIONS=$4
shift 4
PAIRS=("$@")

CONFIGURATION=${BENCH_CONFIGURATION:-Release}
TEST_ID=SessionReplayTests/CaptureWalkBenchmarkTests/testCaptureWalkTime
RESULTS=$WORK/bench-results.txt

UDID=${BENCH_SIMULATOR_UDID:-$("$REPO/Scripts/ci/resolve-simulator.sh" iOS)}
DESTINATION="platform=iOS Simulator,id=$UDID,arch=arm64"
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >/dev/null
echo "simulator $UDID $(xcodebuild -version | head -1) configuration=$CONFIGURATION" | tee -a "$RESULTS"

xcodebuild_for() {
  local sha=$1 action=$2
  (cd "$WORK/src-$sha" && OTEL_SWIFT_ENABLE_ALL_TRAITS=1 xcodebuild "$action" \
    -workspace . -scheme opentelemetry-swift-Package -configuration "$CONFIGURATION" \
    -destination "$DESTINATION" -derivedDataPath "$WORK/dd-$sha" \
    -clonedSourcePackagesDirPath "$WORK/spm" \
    -only-testing:"$TEST_ID" ENABLE_TESTABILITY=YES)
}

SHAS=()
for pair in "${PAIRS[@]}"; do
  IFS=: read -r _ base fix <<<"$pair"
  SHAS+=("$base" "$fix")
done
for sha in $(printf '%s\n' "${SHAS[@]}" | awk '!seen[$0]++'); do
  if [ ! -d "$WORK/src-$sha" ]; then
    git -C "$REPO" worktree add --detach "$WORK/src-$sha" "$sha" >/dev/null
  fi
  cp "$BENCH_SWIFT" "$WORK/src-$sha/Tests/InstrumentationTests/SessionReplayTests/"
  if [ -f "$REPO/Scripts/bench/round8-pins.json" ]; then cp "$REPO/Scripts/bench/round8-pins.json" "$WORK/src-$sha/Package.resolved"; fi
  if [ ! -f "$WORK/dd-$sha/.built" ]; then
    start=$(date +%s)
    xcodebuild_for "$sha" build-for-testing >"$WORK/logs/build-$sha.log" 2>&1 \
      || { tail -40 "$WORK/logs/build-$sha.log"; exit 1; }
    touch "$WORK/dd-$sha/.built"
    echo "built $sha in $(( $(date +%s) - start ))s"
  fi
done

for pair in "${PAIRS[@]}"; do
  IFS=: read -r name base fix <<<"$pair"
  for iteration in $(seq 1 "$ALTERNATIONS"); do
    for arm in base fix; do
      if [ "$arm" = base ]; then sha=$base; else sha=$fix; fi
      log="$WORK/logs/$name-$iteration-$arm.log"
      xcodebuild_for "$sha" test-without-building >"$log" 2>&1 || { tail -40 "$log"; exit 1; }
      line=$(grep -o 'BENCH .*' "$log" | head -1)
      [ -n "$line" ] || { echo "no BENCH line in $log"; exit 1; }
      echo "pair=$name arm=$arm iteration=$iteration sha=$sha $line" | tee -a "$RESULTS"
    done
  done
done
