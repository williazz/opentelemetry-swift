#!/usr/bin/env bash
# Usage: apply.sh <app-dir> [sdk-revision]
# Clones Pocket Casts iOS at pin.json's commit into <app-dir> (or reuses a clone there), resets its
# tracked files to that commit, applies sdk.patch, pins the OpenTelemetry Swift package to
# <sdk-revision> (default: pin.json's sdk_revision) and writes the external-contributor credentials
# stub (`make external_contributor`: empty placeholders, no keys). Safe to rerun; untracked files
# such as .revyl/ and build/ are kept.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
app_dir=${1:?usage: apply.sh <app-dir> [sdk-revision]}
pin() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$here/pin.json" "$1"; }
repo=$(pin repo)
commit=$(pin commit)
sdk_revision=${2:-$(pin sdk_revision)}
[[ $sdk_revision =~ ^[0-9a-f]{40}$ ]] || { echo "sdk-revision must be a 40-hex commit: $sdk_revision" >&2; exit 2; }

[[ -d $app_dir/.git ]] || git clone --quiet --filter=blob:none "$repo" "$app_dir"
git -C "$app_dir" cat-file -e "$commit^{commit}" 2>/dev/null || git -C "$app_dir" fetch --quiet origin "$commit"
git -C "$app_dir" checkout --quiet --force --detach "$commit"
rm -f "$app_dir/podcasts/Main/SessionReplayTelemetry.swift" \
  "$app_dir/podcasts.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
git -C "$app_dir" apply "$here/sdk.patch"

SDK_REVISION="$sdk_revision" perl -0pi -e \
  's/(williazz\/opentelemetry-swift\.git", revision: ")[0-9a-f]{40}/$1$ENV{SDK_REVISION}/' \
  "$app_dir/Modules/Package.swift"
grep -q "opentelemetry-swift.git\", revision: \"$sdk_revision\"" "$app_dir/Modules/Package.swift" \
  || { echo "failed to set the SDK revision" >&2; exit 1; }

creds="$app_dir/podcasts/Credentials"
sed -E 's/%\{[^}]*\}//' "$creds/ApiCredentials.tpl" > "$creds/LocalApiCredentials.swift"
echo "Pocket Casts $commit with OpenTelemetry Swift $sdk_revision in $app_dir"
