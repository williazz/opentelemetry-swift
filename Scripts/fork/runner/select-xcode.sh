#!/bin/bash
# usage: select-xcode.sh <version>
# Makes Xcode_<version>.app the only real Xcode in /Applications and the selected one, so
# setup-xcode's latest-stable and plain xcrun both use it. Other Xcodes move to
# /Applications/.xcodes and stay reachable through symlinks, which setup-xcode skips.
# Drain the runner first: it switches the Xcode under any running job.
set -euo pipefail
keep=Xcode_$1.app
[ -d "/Applications/$keep" ] && [ ! -L "/Applications/$keep" ] || { echo "no /Applications/$keep" >&2; exit 1; }
sudo mkdir -p /Applications/.xcodes
for app in /Applications/Xcode*.app; do
  name=$(basename "$app")
  [ "$name" = "$keep" ] || [ -L "$app" ] && continue
  sudo mv "$app" "/Applications/.xcodes/$name"
  sudo ln -s ".xcodes/$name" "$app"
done
sudo xcode-select -s "/Applications/$keep/Contents/Developer"
xcodebuild -version | head -1
