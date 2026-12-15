#!/bin/bash
# Builds Desk.app (Release) in desktop/mac/build/: the SwiftPM binary, an
# Info.plist (LSUIElement: a menu bar app), the compiled strings, an ad-hoc
# signature, or with DESK_SIGN_ID set (e.g. "Developer ID Application: <name>")
# a Developer ID signature with the hardened runtime and Desk.entitlements,
# ready for notarize.sh.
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
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Desk"
cp Info.plist "$APP/Contents/Info.plist"
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources" >/dev/null
# The permission prompts' own text (Info.plist's usage descriptions) in each language.
xcrun xcstringstool compile Resources/InfoPlist.xcstrings --output-directory "$APP/Contents/Resources" >/dev/null
# The repo sits in iCloud Drive, which tags the bundle with Finder/file
# provider attributes that strict verification refuses: drop them first.
xattr -cr "$APP"
if [ -n "${DESK_SIGN_ID:-}" ]; then
  codesign --force --options runtime --timestamp --entitlements Desk.entitlements --sign "$DESK_SIGN_ID" "$APP"
else
  codesign --force --sign - --timestamp=none "$APP"
fi
codesign --verify --strict "$APP" && echo "built $APP"
