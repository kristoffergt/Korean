#!/bin/bash
# Sends a Developer ID signed build/Desk.app (make_app.sh with DESK_SIGN_ID) to
# Apple's notary service, staples the ticket to it and zips the result as
# build/Desk-Mac.zip, which opens without the "Apple could not verify" warning.
# The credentials are a notarytool keychain profile on this Mac (default
# "desk-notary", made with `xcrun notarytool store-credentials`); nothing
# secret is in the repo.
# Usage: desktop/mac/notarize.sh [profile]   (DESK_OUT as for make_app.sh)
set -euo pipefail
cd "$(dirname "$0")"
PROFILE="${1:-desk-notary}"
OUT="${DESK_OUT:-build}"
APP="$OUT/Desk.app"
codesign --verify --strict --deep "$APP"
codesign -dvv "$APP" 2>&1 | grep "Authority=Developer ID Application" >/dev/null || { echo "not signed with a Developer ID"; exit 2; }
rm -f "$OUT/Desk-notarize.zip" "$OUT/Desk-Mac.zip"
ditto -c -k --keepParent "$APP" "$OUT/Desk-notarize.zip"
# On GitHub the key comes as a file (NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER).
if [ -n "${NOTARY_KEY_PATH:-}" ]; then
  xcrun notarytool submit "$OUT/Desk-notarize.zip" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait
else
  xcrun notarytool submit "$OUT/Desk-notarize.zip" --keychain-profile "$PROFILE" --wait
fi
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl -a -vvv -t exec "$APP"
ditto -c -k --keepParent "$APP" "$OUT/Desk-Mac.zip"
rm -f "$OUT/Desk-notarize.zip"
echo "notarized $OUT/Desk-Mac.zip"
