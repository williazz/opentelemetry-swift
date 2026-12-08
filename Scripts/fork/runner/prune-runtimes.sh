#!/bin/bash
# usage: [DRY_RUN=1] ./prune-runtimes.sh
# Deletes simulator runtimes nothing uses, to keep disk free. It keeps every runtime that:
# - the selected Xcode resolves for one of its SDKs (`simctl runtime match list`);
# - has at least one device, which covers what pin-simulators.sh set up for the jobs;
# - is its platform's newest released runtime, so the Mac can go back to its stock Xcode.
# It deletes nothing if it can't read the selected Xcode's matches. Drain the runner first.
set -euo pipefail
matches=$(xcrun simctl runtime match list -j) || { echo "can't read runtime matches; deleting nothing" >&2; exit 1; }
keep_builds=$(jq -r '.[] | .chosenRuntimeBuild, .defaultBuild, .preferredBuild // empty' <<<"$matches" | sort -u)
[ -n "$keep_builds" ] || { echo "the selected Xcode resolves no runtime; deleting nothing" >&2; exit 1; }
with_devices=$(xcrun simctl list devices -j | jq -r '.devices | to_entries[] | select(.value | length > 0) | .key')
xcrun simctl runtime list -j | jq -r \
  --arg keep "$keep_builds" --arg used "$with_devices" '
  ($keep | split("\n")) as $keep | ($used | split("\n")) as $used
  | [.[] | . + {beta: (.build | test("[a-z]$"))}] | group_by(.platformIdentifier)[]
  | (map(select(.beta | not)) | max_by(.version | split(".") | map(tonumber)) | .identifier) as $newest
  | .[] | select(.identifier != $newest and (.build | IN($keep[]) | not)
                 and (.runtimeIdentifier | IN($used[]) | not))
  | [.identifier, .platformIdentifier, .version, .build] | @tsv' |
while IFS=$'\t' read -r id platform version build; do
  echo "${DRY_RUN:+would be }deleting ${platform##*.} $version ($build)"
  [ -z "${DRY_RUN:-}" ] || continue
  # A runtime installed as a MobileAsset can fail with "did not reclaim its MobileAsset";
  # Apple's fix is to re-register it and delete it again.
  xcrun simctl runtime delete "$id" 2>/dev/null ||
    { xcrun simctl runtime scan-and-mount >/dev/null 2>&1; xcrun simctl runtime delete "$id"; } ||
    echo "could not delete ${platform##*.} $version ($build)"
done
df -g /System/Volumes/Data | awk 'NR == 2 { print $4 " GB free" }'
