#!/usr/bin/env bash
# Checks out LocalSend at pin.json's commit in <app-dir> and adds the replay eval: the
# opentelemetry_session_replay and otel_eval_telemetry plugins, copied from this checkout into
# <app-dir>/app/otel/, both pinned to <sdk-revision>, and ReplayEval.start() after runApp in main().
# Running it again resets the checkout; it keeps .revyl/.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
eval_dir="$(cd "$here/../.." && pwd)"
repo_root="$(cd "$eval_dir/../../.." && pwd)"
app_dir="${1:?usage: apply.sh <app-dir> [<sdk-revision>]}"
pin() { python3 -c "import json,sys; print(json.load(open('$here/pin.json'))[sys.argv[1]])" "$1"; }
sdk_revision="${2:-$(pin sdk_revision)}"
[[ "$sdk_revision" =~ ^[0-9a-f]{40}$ ]] || { echo "sdk-revision must be a full commit SHA" >&2; exit 2; }

if [ ! -d "$app_dir/.git" ]; then
  git init -q "$app_dir"
  git -C "$app_dir" remote add origin "$(pin repo)"
fi
git -C "$app_dir" fetch -q --depth 1 origin "$(pin commit)"
git -C "$app_dir" checkout -q --force --detach "$(pin commit)"
git -C "$app_dir" clean -q -fdx -e .revyl/

app="$app_dir/$(pin app_subdir)"
mkdir -p "$app/otel"
cp -R "$repo_root/flutter/opentelemetry_session_replay" "$app/otel/"
cp -R "$eval_dir/flutter/otel_eval_telemetry" "$app/otel/"
rm -rf "$app/otel/"*/.dart_tool "$app/otel/"*/test

python3 - "$app" "$sdk_revision" <<'PY'
import glob, re, sys
app, revision = sys.argv[1], sys.argv[2]
for path in glob.glob(f"{app}/otel/*/ios/*/Package.swift"):
    text = open(path).read()
    text, n = re.subn(r'(opentelemetry-swift\.git", revision: ")[^"]+(")', lambda m: m.group(1) + revision + m.group(2), text)
    assert n == 1, path
    open(path, "w").write(text)
path = f"{app}/pubspec.yaml"
text = open(path).read()
anchor = "dependencies:\n"
assert text.count(anchor) >= 1
text = text.replace(anchor, anchor + "  otel_eval_telemetry:\n    path: otel/otel_eval_telemetry\n"
                    "  opentelemetry_session_replay:\n    path: otel/opentelemetry_session_replay\n", 1)
open(path, "w").write(text)
path = f"{app}/lib/main.dart"
text = open(path).read()
start = text.index("Future<void> main(List<String> args) async {\n")
end = text.index("\n  );\n}\n", text.index("  runApp(", start)) + len("\n  );\n")
text = text[:end] + "  ReplayEval.start();\n" + text[end:]
text = "import 'package:otel_eval_telemetry/otel_eval_telemetry.dart';\n" + text
open(path, "w").write(text)
path = f"{app}/ios/Runner.xcodeproj/project.pbxproj"
text, n = re.subn(r"IPHONEOS_DEPLOYMENT_TARGET = 1[34]\.0;", "IPHONEOS_DEPLOYMENT_TARGET = 15.0;", open(path).read())
assert n >= 1
open(path, "w").write(text)
path = f"{app}/ios/Podfile"
text = open(path).read()
old = "    flutter_additional_ios_build_settings(target)\n"
assert old in text
text = text.replace("platform :ios, '13.0'", "platform :ios, '15.0'")
text = text.replace(old, old + "    target.build_configurations.each { |c| c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.0' }\n")
text = text.replace("post_install do |installer|\n", "post_install do |installer|\n"
                    "  installer.pods_project.build_configurations.each { |c| c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.0' }\n")
open(path, "w").write(text)
PY
echo "LocalSend $(pin commit) with opentelemetry-swift $sdk_revision in $app_dir"
