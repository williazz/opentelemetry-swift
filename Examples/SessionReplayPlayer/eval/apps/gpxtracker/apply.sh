#!/usr/bin/env bash
# Usage: apply.sh <app-dir> [<sdk-revision>]
# Checks out Open GPX Tracker at pin.json's commit into <app-dir> (or reuses it), resets the files
# sdk.patch touches, applies sdk.patch and sets the OpenTelemetry Swift revision (default:
# pin.json's). Rerunning it is safe.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app_dir="${1:?usage: apply.sh <app-dir> [<sdk-revision>]}"
pin() { python3 -c "import json,sys; print(json.load(open('$here/pin.json'))[sys.argv[1]])" "$1"; }
repo="$(pin repo)"
commit="$(pin commit)"
sdk_revision="${2:-$(pin sdk_revision)}"

if [[ ! -d "$app_dir/.git" ]]; then
  git init -q "$app_dir"
  git -C "$app_dir" remote add origin "$repo"
fi
cd "$app_dir"
if [[ "$(git rev-parse -q --verify HEAD 2>/dev/null || true)" != "$commit" ]]; then
  git fetch -q --depth 1 origin "$commit"
  git checkout -q --detach "$commit"
fi

pbxproj=OpenGpxTracker.xcodeproj/project.pbxproj
delegate=OpenGpxTracker/AppDelegate.swift
plist=OpenGpxTracker/Info.plist
map_controller=OpenGpxTracker/ViewController.swift
git checkout -q -- "$pbxproj" "$delegate" "$plist" "$map_controller"
rm -f OpenGpxTracker/ReplayTelemetry.swift OpenGpxTracker/SceneDelegate.swift
git apply "$here/sdk.patch"

SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/(williazz\/opentelemetry-swift\.git";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$pbxproj"
grep -q "revision = $sdk_revision;" "$pbxproj" || { echo "failed to set the SDK revision" >&2; exit 1; }

echo "Open GPX Tracker $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
