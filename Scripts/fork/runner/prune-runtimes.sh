#!/bin/bash
# usage: ./prune-runtimes.sh [pinned version, default 26.5]
# Deletes simulator runtimes the jobs don't use, to keep disk free. Keeps the pinned
# version that pin-simulators.sh gives devices, plus each platform's newest released
# runtime, so the Mac can go back to its stock Xcode. Drain the runner first.
set -euo pipefail
pin=${1:-26.5}
xcrun simctl runtime list -j | jq -r --arg pin "$pin" '
  [.[] | . + {beta: (.build | test("[a-z]$"))}] | group_by(.platformIdentifier)[]
  | (map(select(.beta | not)) | max_by(.version | split(".") | map(tonumber)) | .identifier) as $newest
  | .[] | select(.version != $pin and .identifier != $newest)
  | [.identifier, .platformIdentifier, .version, .build] | @tsv' |
while IFS=$'\t' read -r id platform version build; do
  echo "deleting ${platform##*.} $version ($build)"
  # A runtime installed as a MobileAsset can fail with "did not reclaim its MobileAsset";
  # Apple's fix is to re-register it and delete it again.
  xcrun simctl runtime delete "$id" 2>/dev/null ||
    { xcrun simctl runtime scan-and-mount >/dev/null 2>&1; xcrun simctl runtime delete "$id"; } ||
    echo "could not delete ${platform##*.} $version ($build)"
done
df -g /System/Volumes/Data | awk 'NR == 2 { print $4 " GB free" }'
