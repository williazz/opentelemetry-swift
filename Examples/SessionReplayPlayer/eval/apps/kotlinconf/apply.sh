#!/usr/bin/env bash
# Clones KotlinConf at the pinned commit into <app-dir>, resets the files sdk.patch touches,
# applies sdk.patch and points the OpenTelemetry Swift package at <sdk-revision> (default:
# pin.json's sdk_revision). Safe to rerun: an existing checkout is reused, untracked files such
# as .revyl/ are kept.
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

[[ -d "$app_dir/.git" ]] || git clone --quiet --filter=blob:none --no-checkout "$repo" "$app_dir"
cd "$app_dir"
git cat-file -e "$commit^{commit}" 2>/dev/null || git fetch --quiet origin "$commit"
ios=app/iosApp
pbxproj=$ios/KotlinConf.xcodeproj/project.pbxproj
shim=$ios/iosApp/ReplayTelemetry.swift
git reset --quiet -- "$shim" 2>/dev/null || true
rm -f "$shim"
git checkout --quiet --force --detach "$commit"
git apply "$here/sdk.patch"

# The package reference holds the SDK revision.
SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/(williazz\/opentelemetry-swift\.git";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$pbxproj"
grep -q "revision = $sdk_revision;" "$pbxproj" || { echo "failed to set the SDK revision" >&2; exit 1; }
echo "KotlinConf $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
