#!/usr/bin/env bash
# Clones BikeShare at the pinned commit into <app-dir>, resets its tracked files, applies sdk.patch and
# points the OpenTelemetry Swift package at <sdk-revision> (default: pin.json's sdk_revision).
# Safe to rerun: an existing checkout is reused; ignored files (Gradle's build/ and .gradle/) and
# .revyl/ are kept.
#
#   ./apply.sh <app-dir> [<sdk-revision>]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
app_dir="${1:?usage: apply.sh <app-dir> [<sdk-revision>]}"
pin() { python3 -c "import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])" "$here/pin.json" "$1"; }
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
fi
git checkout --quiet --force --detach "$commit"
git clean -fdq -e .revyl
git apply "$here/sdk.patch"

pbxproj=ios/BikeShare/BikeShare.xcodeproj/project.pbxproj
resolved=ios/BikeShare/BikeShare.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
# The package reference is the SDK revision's one source; the lockfile pin follows it.
SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/(williazz\/opentelemetry-swift\.git";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$pbxproj"
SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/("location" : "https:\/\/github\.com\/williazz\/opentelemetry-swift\.git",\s*"state" : \{\s*"revision" : ")[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$resolved"
grep -q "revision = $sdk_revision;" "$pbxproj" && grep -q "\"revision\" : \"$sdk_revision\"" "$resolved" || { echo "failed to set the SDK revision" >&2; exit 1; }
echo "BikeShare $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
