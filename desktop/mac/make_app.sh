#!/bin/bash
# Builds Desk.app (Release) in desktop/mac/build/: the SwiftPM binary, an
# Info.plist (LSUIElement: a menu bar app), the compiled strings, an ad-hoc
# signature. Developer ID signing and notarization come later.
# Usage: desktop/mac/make_app.sh   (run it under the Mac's heavy-job lock)
#        DESK_OUT=<folder> desktop/mac/make_app.sh  puts Desk.app there instead.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --arch arm64 -j 2 2>&1 | tail -20
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Desk"
OUT="${DESK_OUT:-build}"
APP="$OUT/Desk.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Desk"
cp Info.plist "$APP/Contents/Info.plist"
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources" >/dev/null
# The repo sits in iCloud Drive, which tags the bundle with Finder/file
# provider attributes that strict verification refuses: drop them first.
xattr -cr "$APP"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP" && echo "built $APP"
