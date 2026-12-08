#!/usr/bin/env bash
# Builds the .NET Conf app for the arm64 iOS simulator with session replay, from the root of an
# apply.sh checkout on a Revyl macOS runner: installs the .NET SDK and maui-ios workload set
# pinned by global.json under ~/.dotnet (cached), builds replay-shim/ into ReplayShim.xcframework,
# then builds the MAUI app, which links and embeds it. The .app lands in dist/.
# The runner's build shell cannot reach /tmp, where .NET keeps named-mutex files by default, so
# DOTNET_SANDBOX_APPLICATION_GROUP_ID moves them under ~/Library/Group Containers.
set -euo pipefail

echo "TMPDIR=${TMPDIR:-unset}"; ls -ld /tmp /private/tmp 2>&1 || true
export TMPDIR="$HOME/.revyl-build-tmp/" DOTNET_SANDBOX_APPLICATION_GROUP_ID=dotnetconf-replay-build
mkdir -p "$TMPDIR" "$HOME/Library/Group Containers/$DOTNET_SANDBOX_APPLICATION_GROUP_ID"
export DOTNET_ROOT="$HOME/.dotnet" DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1
export PATH="$DOTNET_ROOT:$PATH"
json() { /usr/bin/python3 -c "import json,sys; d=json.load(open('global.json')); print(d$1)"; }
sdk="$(json "['sdk']['version']")"
workload="$(json "['workload']['version']")"

xcodebuild -version
if ! dotnet --list-sdks 2>/dev/null | grep -q "^$sdk "; then
  curl -fsSL https://dot.net/v1/dotnet-install.sh -o "$HOME/dotnet-install.sh"
  bash "$HOME/dotnet-install.sh" --version "$sdk" --install-dir "$DOTNET_ROOT"
fi
dotnet --version
if ! dotnet workload list 2>/dev/null | grep -q "^ *maui-ios "; then
  dotnet workload install maui-ios --version "$workload"
fi
dotnet workload list

derived="$HOME/replay-shim-derived-data"
(cd replay-shim && xcodebuild -scheme ReplayShim -configuration Release \
  -destination 'generic/platform=iOS Simulator' ARCHS=arm64 \
  -derivedDataPath "$derived" -skipPackagePluginValidation -skipMacroValidation build)
framework="$(find "$derived/Build/Products/Release-iphonesimulator" -maxdepth 3 -type d -name ReplayShim.framework | head -1)"
[ -n "$framework" ] || { echo "ReplayShim.framework not found" >&2; exit 1; }
nm -gU "$framework/ReplayShim" | grep -q '_replay_start$' || { echo "replay_start is not exported" >&2; exit 1; }
otool -L "$framework/ReplayShim"
rm -rf replay-shim/ReplayShim.xcframework
xcodebuild -create-xcframework -framework "$framework" -output replay-shim/ReplayShim.xcframework
cat replay-shim/Package.resolved 2>/dev/null || find "$derived" -name Package.resolved -maxdepth 4 -exec cat {} \;

dotnet build src/DotNetConf.App/DotNetConf.App.csproj -c Release -f net11.0-ios \
  -p:MobileTargetFramework=net11.0-ios -p:RuntimeIdentifier=iossimulator-arm64
app="src/DotNetConf.App/bin/Release/net11.0-ios/iossimulator-arm64/DotNetConf.App.app"
[ -d "$app/Frameworks/ReplayShim.framework" ] || { echo "ReplayShim.framework is not embedded in $app" >&2; exit 1; }
otool -L "$app/DotNetConf.App" | grep -i replayshim
rm -rf dist && mkdir -p dist && cp -R "$app" dist/
