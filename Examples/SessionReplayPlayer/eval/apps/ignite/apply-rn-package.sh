#!/usr/bin/env bash
# Adds the optional React Native package (react-native/session-replay) to an Ignite demo that
# apply.sh made: vendors the package into <app-dir>/vendor, then applies rn-package.patch, which
# depends on it, names screens from the navigation container and masks or hides two welcome texts.
#   ./apply-rn-package.sh <app-dir>
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
app_dir=${1:?usage: apply-rn-package.sh <app-dir>}
package="$here/../../../../../react-native/session-replay"
vendored="$app_dir/vendor/otel-session-replay-react-native"

rm -rf "$vendored" && mkdir -p "$vendored"
cp -R "$package/src" "$package/ios" "$package/otel-session-replay-react-native.podspec" "$vendored/"
python3 - "$package/package.json" "$vendored/package.json" <<'PY'
import json, sys
manifest = json.load(open(sys.argv[1]))
for key in ("devDependencies", "scripts"):
    manifest.pop(key, None)
open(sys.argv[2], "w").write(json.dumps(manifest, indent=2) + "\n")
PY
cd "$app_dir"
git apply "$here/rn-package.patch"
echo "react native package added to $app_dir"
