#!/bin/bash
# usage: disk-guard.sh started|completed|clean
# The runner's job hooks: install-guard.sh links job-started.sh and job-completed.sh to
# it and names them in ~/actions-runner/.env, and the link's name picks the mode.
# completed: empties _work/_temp, which holds only the finished job's files, and clears
#   build output if the disk is below CLEAN_BELOW_GB free.
# started:   clears build output if the disk is below CLEAN_BELOW_GB free, then fails the
#   job before it runs if the disk is still below FAIL_BELOW_GB.
# clean:     clears _work/_temp and all build output now. Drain the runner first.
set -uo pipefail
CLEAN_BELOW_GB=${CLEAN_BELOW_GB:-20}
FAIL_BELOW_GB=${FAIL_BELOW_GB:-10}
runner=$(cd "$(dirname "$0")" && pwd)
work=$runner/_work
free_gb() { df -g /System/Volumes/Data | awk 'NR == 2 { print $4 }'; }
clear_temp() { find "$work/_temp" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null; }
clear_builds() {
  rm -rf "$runner/../Library/Developer/Xcode/DerivedData"
  find "$work" -mindepth 3 -maxdepth 6 -type d \( -name .build -o -name .derivedData -o -name DerivedData \) \
    -prune -exec rm -rf {} + 2>/dev/null
  xcrun simctl delete unavailable 2>/dev/null
}
mode=${1:-$(basename "$0" .sh)}
case ${mode#job-} in
  completed)
    clear_temp
    [ "$(free_gb)" -ge "$CLEAN_BELOW_GB" ] || clear_builds ;;
  started)
    if [ "$(free_gb)" -lt "$CLEAN_BELOW_GB" ]; then
      echo "disk-guard: $(free_gb) GB free, below $CLEAN_BELOW_GB; clearing build output"
      clear_builds
    fi
    free=$(free_gb)
    echo "disk-guard: $free GB free on ${RUNNER_NAME:-this runner}"
    if [ "$free" -lt "$FAIL_BELOW_GB" ]; then
      echo "::error::${RUNNER_NAME:-runner} has $free GB free, below the $FAIL_BELOW_GB GB floor; failing before the job runs"
      exit 1
    fi ;;
  clean)
    clear_temp; clear_builds; echo "disk-guard: $(free_gb) GB free" ;;
  *) echo "usage: $0 started|completed|clean" >&2; exit 2 ;;
esac
