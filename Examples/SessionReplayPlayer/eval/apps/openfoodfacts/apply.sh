#!/usr/bin/env bash
# Clones Open Food Facts (smooth-app) at the pinned commit into <app-dir>, resets the files
# sdk.patch and the Flutter plugin touch, applies sdk.patch, points the OpenTelemetry Swift package
# at <sdk-revision> (default: pin.json's sdk_revision) and adds the fork's Flutter plugin at the same
# revision with ../flutter_replay_plugin.py. Safe to rerun: an existing checkout is reused and
# .revyl/ is kept.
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

ios=packages/smooth_app/ios
pbxproj=$ios/Runner.xcodeproj/project.pbxproj
git checkout --quiet -- "$pbxproj" "$ios/Runner/AppDelegate.swift" "$ios/Podfile" \
  packages/smooth_app/pubspec.yaml packages/smooth_app/lib/main.dart
rm -f "$ios/Runner/ReplayTelemetry.swift"
git apply "$here/sdk.patch"

# The package reference holds the SDK revision.
SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/(williazz\/opentelemetry-swift\.git";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$pbxproj"
grep -q "revision = $sdk_revision;" "$pbxproj" || { echo "failed to set the SDK revision" >&2; exit 1; }
python3 "$here/../flutter_replay_plugin.py" packages/smooth_app "$sdk_revision" packages/smooth_app/lib/main.dart
echo "Open Food Facts $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
