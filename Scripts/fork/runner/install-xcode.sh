#!/bin/bash
# usage: install-xcode.sh <version> <file holding the .xip URL>
# Installs /Applications/Xcode_<version>.app beside the existing Xcode. Safe while jobs run.
set -euo pipefail
version=$1 url_file=$2
app=/Applications/Xcode_$version.app
if [ ! -d "$app" ]; then
  work=$(mktemp -d /tmp/xcode.XXXX)
  curl -fsS --retry 3 -o "$work/Xcode.xip" "$(cat "$url_file")"
  rm -f "$url_file"
  (cd "$work" && xip --expand Xcode.xip >/dev/null && rm Xcode.xip)
  sudo mv "$work/Xcode.app" "$app"
  rm -rf "$work"
fi
rm -f "$url_file"
sudo "$app/Contents/Developer/usr/bin/xcodebuild" -license accept
sudo DEVELOPER_DIR="$app/Contents/Developer" "$app/Contents/Developer/usr/bin/xcodebuild" -runFirstLaunch >/dev/null
/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/version.plist"
