#!/usr/bin/env bash
# Clones Bitkit at the pinned commit into <app-dir>, resets the files sdk.patch touches, applies it
# and points the OpenTelemetry Swift package at <sdk-revision> (default: pin.json's sdk_revision).
# Safe to rerun: an existing checkout is reused and untracked files such as .revyl/ are kept.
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
  git checkout --quiet --force --detach "$commit"
fi

pbxproj=Bitkit.xcodeproj/project.pbxproj
resolved=Bitkit.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
entitlements=Bitkit/Bitkit.entitlements
git checkout --quiet -- "$pbxproj" "$resolved" Bitkit/BitkitApp.swift "$entitlements"
rm -f Bitkit/ReplayTelemetry.swift
git apply "$here/sdk.patch"

# Env.keychainGroup hard-codes the team prefix KYH47R284B. A simulator build signed to run
# locally has no team, so $(AppIdentifierPrefix) would expand empty and the entitled groups
# would not match the one the app asks for; spell the prefix out instead.
sed -i.bak 's/\$(AppIdentifierPrefix)/KYH47R284B./' "$entitlements" && rm -f "$entitlements.bak"

# The package reference is the SDK revision's one source; the lockfile pin follows it.
SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/(williazz\/opentelemetry-swift\.git";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$pbxproj"
SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/("location" : "https:\/\/github\.com\/williazz\/opentelemetry-swift\.git",\s*"state" : \{\s*"revision" : ")[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$resolved"
grep -q "revision = $sdk_revision;" "$pbxproj" || { echo "failed to set the SDK revision" >&2; exit 1; }
grep -q "\"revision\" : \"$sdk_revision\"" "$resolved" || { echo "failed to pin the SDK revision" >&2; exit 1; }
echo "Bitkit $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
