#!/usr/bin/env bash
# resign.sh <in.app> <bundle-id> <out-dir> [profile-name]
set -euo pipefail
in="$1"; bid="$2"; outdir="$3"; pname="${4:-iOS Team Provisioning Profile: *}"
ident=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
pdir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
profile=""
for f in "$pdir"/*.mobileprovision; do
  [ "$(security cms -D -i "$f" | plutil -extract Name raw -o - -)" = "$pname" ] && profile="$f"
done
[ -n "$profile" ] || { echo "no profile $pname" >&2; exit 2; }
team=$(security cms -D -i "$profile" | plutil -extract TeamIdentifier.0 raw -o - -)
mkdir -p "$outdir"; app="$outdir/$(basename "$in")"; rm -rf "$app"; cp -R "$in" "$app"
rm -rf "$app/PlugIns" "$app/Extensions" "$app/Watch" "$app/AppClips" "$app/_CodeSignature"
plutil -replace CFBundleIdentifier -string "$bid" "$app/Info.plist"
cp "$profile" "$app/embedded.mobileprovision"
ents="$outdir/$(basename "$in" .app).entitlements"
security cms -D -i "$profile" > "$outdir/profile.plist"
/usr/libexec/PlistBuddy -x -c "Print :Entitlements" "$outdir/profile.plist" > "$ents"
plutil -replace application-identifier -string "$team.$bid" "$ents"
plutil -remove aps-environment "$ents" 2>/dev/null || true
find "$app" -depth \( -name "*.framework" -o -name "*.dylib" \) | while read -r f; do codesign --force --sign "$ident" --timestamp=none "$f" >/dev/null 2>&1; done
codesign --force --sign "$ident" --timestamp=none --entitlements "$ents" "$app"
codesign --verify --deep --strict "$app" && echo "signed $app as $bid (team $team)"
