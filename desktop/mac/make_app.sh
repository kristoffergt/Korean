#!/bin/bash
# Builds Desk.app (Release) in desktop/mac/build/: the SwiftPM binary, an
# Info.plist (LSUIElement: a menu bar app), the compiled strings, an ad-hoc
# signature, or with DESK_SIGN_ID set (e.g. "Developer ID Application: <name>")
# a Developer ID signature with the hardened runtime and Desk.entitlements,
# ready for notarize.sh. Sparkle.framework (updates) goes into
# Contents/Frameworks without its XPC services: Desk is not sandboxed, and
# Sparkle's documentation says such an app may remove them.
# DESK_PLIST=<file> uses another Info.plist (a test copy's).
# Usage: desktop/mac/make_app.sh   (run it under the Mac's heavy-job lock)
#        DESK_OUT=<folder> desktop/mac/make_app.sh  puts Desk.app there instead.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --arch arm64 -j 2 2>&1 | tail -20
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Desk"
# DESK_OUT puts the app somewhere else: on this Mac the repo is in iCloud
# Drive, which re-tags a bundle while a Developer ID signature is made.
OUT="${DESK_OUT:-build}"
APP="$OUT/Desk.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/Desk"
cp "${DESK_PLIST:-Info.plist}" "$APP/Contents/Info.plist"
# Sparkle: the framework SwiftPM put beside the binary, symlinks kept.
FW="$APP/Contents/Frameworks/Sparkle.framework"
ditto "$(dirname "$BIN")/Sparkle.framework" "$FW"
rm -rf "$FW/Versions/B/XPCServices" "$FW/XPCServices"
otool -l "$APP/Contents/MacOS/Desk" | grep -q "@executable_path/../Frameworks" \
  || install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Desk"
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources" >/dev/null
# The permission prompts' own text (Info.plist's usage descriptions) in each language.
xcrun xcstringstool compile Resources/InfoPlist.xcstrings --output-directory "$APP/Contents/Resources" >/dev/null
# The repo sits in iCloud Drive, which tags the bundle with Finder/file
# provider attributes that strict verification refuses: drop them first.
xattr -cr "$APP"
# Inside out, as Sparkle's documentation signs it for a Developer ID: its
# helpers, then the framework, then the app with Desk's entitlements.
if [ -n "${DESK_SIGN_ID:-}" ]; then
  SIGN=(codesign --force --options runtime --timestamp --sign "$DESK_SIGN_ID")
else
  SIGN=(codesign --force --sign - --timestamp=none)
fi
"${SIGN[@]}" "$FW/Versions/B/Autoupdate"
"${SIGN[@]}" "$FW/Versions/B/Updater.app"
"${SIGN[@]}" "$FW"
"${SIGN[@]}" --entitlements Desk.entitlements "$APP"
codesign --verify --strict --deep "$APP" && echo "built $APP"
