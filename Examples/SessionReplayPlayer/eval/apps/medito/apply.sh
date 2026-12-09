#!/usr/bin/env bash
# Checks out Medito at pin.json's commit in <app-dir>, adds the SDK with sdk.patch, applies the
# mock-mode build changes in build.patch, pins the SDK package to <sdk-revision> (default:
# pin.json's sdk_revision), adds the fork's Flutter plugin at the same revision with
# ../flutter_replay_plugin.py, and copies revylignore to .revylignore. Safe to run again; keeps .revyl/.
#
#   ./apply.sh <app-dir> [<sdk-revision>]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
app_dir="${1:?usage: apply.sh <app-dir> [<sdk-revision>]}"
pin() { python3 -c "import json,sys; print(json.load(open('$here/pin.json'))[sys.argv[1]])" "$1"; }
repo="$(pin repo)"
commit="$(pin commit)"
sdk_revision="${2:-$(pin sdk_revision)}"
[[ "$sdk_revision" =~ ^[0-9a-f]{40}$ ]] || { echo "sdk-revision must be a full commit SHA" >&2; exit 2; }

if [ ! -d "$app_dir/.git" ]; then
  git init -q "$app_dir"
  git -C "$app_dir" remote add origin "$repo"
fi
git -C "$app_dir" fetch -q --depth 1 origin "$commit"
git -C "$app_dir" checkout -q --force --detach "$commit"
git -C "$app_dir" clean -q -fdx -e .revyl/
git -C "$app_dir" apply "$here/sdk.patch"
git -C "$app_dir" apply "$here/build.patch"
# Unreferenced by any build configuration, but it carries backend defines; the eval builds only
# against the app's mock mode, so drop it rather than risk it reaching a build.
rm -f "$app_dir/ios/Flutter/Dart-Defines.xcconfig"
cp "$here/revylignore" "$app_dir/.revylignore"

# FirebaseApp.configure() needs a well-formed GoogleService-Info.plist; the real one is a CI secret.
# This placeholder's API_KEY is assembled here so no key-shaped literal is committed.
mkdir -p "$app_dir/ios/ReplayEval"
python3 - "$app_dir/ios/ReplayEval/GoogleService-Info.plist" <<'PY'
import plistlib, sys
placeholder = {
    "API_KEY": "AI" + "za" + "ReplayEvalPlaceholder".ljust(35, "0"),
    "GCM_SENDER_ID": "000000000000",
    "PLIST_VERSION": "1",
    "BUNDLE_ID": "org.meditofoundation",
    "PROJECT_ID": "replay-eval-placeholder",
    "IS_ADS_ENABLED": False,
    "IS_ANALYTICS_ENABLED": False,
    "IS_APPINVITE_ENABLED": False,
    "IS_GCM_ENABLED": False,
    "IS_SIGNIN_ENABLED": False,
    "GOOGLE_APP_ID": "1:000000000000:ios:0000000000000000",
}
with open(sys.argv[1], "wb") as f:
    plistlib.dump(placeholder, f, sort_keys=False)
PY

project="$app_dir/ios/Runner.xcodeproj/project.pbxproj"
python3 - "$project" "$sdk_revision" <<'PY'
import re, sys
path, revision = sys.argv[1], sys.argv[2]
text = open(path).read()
pattern = r'(repositoryURL = "https://github\.com/williazz/opentelemetry-swift\.git";\s*requirement = \{\s*kind = revision;\s*revision = )[0-9a-f]{40}(;)'
text, count = re.subn(pattern, lambda m: m.group(1) + revision + m.group(2), text)
if count != 1:
    sys.exit(f"expected one opentelemetry-swift package reference in {path}, found {count}")
open(path, "w").write(text)
PY
python3 "$here/../flutter_replay_plugin.py" "$app_dir" "$sdk_revision" "$app_dir/lib/main.dart"
echo "Medito $commit (mock mode) with opentelemetry-swift $sdk_revision in $app_dir"
