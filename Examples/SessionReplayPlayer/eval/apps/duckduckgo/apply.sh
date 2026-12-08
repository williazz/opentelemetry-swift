#!/usr/bin/env bash
# Clones DuckDuckGo for iOS (duckduckgo/apple-browsers) at the pinned commit into <app-dir>,
# applies sdk.patch, points the OpenTelemetry Swift package at <sdk-revision> (default: pin.json's
# sdk_revision) and copies revylignore to .revylignore.
# Safe to rerun: an existing checkout is reused and an applied patch is left alone.
#
#   ./apply.sh <app-dir> [<sdk-revision>]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
app_dir="${1:?usage: apply.sh <app-dir> [<sdk-revision>]}"
pin() { python3 -c "import json,sys; print(json.load(open('$here/pin.json'))[sys.argv[1]])" "$1"; }
repo="$(pin repo)"
commit="$(pin commit)"
sdk_revision="${2:-$(pin sdk_revision)}"
[[ "$sdk_revision" =~ ^[0-9a-f]{40}$ ]] || { echo "sdk revision must be a full 40-character SHA" >&2; exit 2; }

if [[ ! -d "$app_dir/.git" ]]; then
  git clone --filter=blob:none --no-checkout "$repo" "$app_dir"
fi
cd "$app_dir"
if [[ "$(git rev-parse HEAD 2>/dev/null)" != "$commit" ]]; then
  git fetch --quiet origin "$commit" 2>/dev/null || true
  git checkout --quiet --detach "$commit"
fi

pbxproj=iOS/DuckDuckGo-iOS.xcodeproj/project.pbxproj
resolved=iOS/DuckDuckGo-iOS.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
delegate=iOS/DuckDuckGo/Application/AppLifecycle/AppDelegate.swift

if git apply --reverse --check "$here/sdk.patch" 2>/dev/null; then
  echo "sdk.patch already applied"
elif git apply --check "$here/sdk.patch" 2>/dev/null; then
  git apply "$here/sdk.patch"
else
  # The patch's own SDK revision may have been replaced by an earlier run.
  git checkout --quiet -- "$pbxproj" "$resolved" "$delegate"
  git apply "$here/sdk.patch"
fi

# The package reference is the SDK revision's one source; the lockfile pin follows it.
SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/(williazz\/opentelemetry-swift\.git";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$pbxproj"
SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/("location" : "https:\/\/github\.com\/williazz\/opentelemetry-swift\.git",\s*"state" : \{\s*"revision" : ")[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$resolved"
grep -q "revision = $sdk_revision;" "$pbxproj" && grep -q "\"revision\" : \"$sdk_revision\"" "$resolved" \
  || { echo "failed to set the SDK revision" >&2; exit 1; }
cp "$here/revylignore" .revylignore
echo "DuckDuckGo for iOS $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
