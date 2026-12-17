#!/bin/bash
# Builds a release zip of Blink.app for GitHub Releases.
#
#   scripts/release.sh
#
# Optional environment:
#   SIGN_IDENTITY   "Developer ID Application: Your Name (TEAMID)". Without it the
#                   app is ad-hoc signed and users will see a Gatekeeper warning.
#   NOTARY_PROFILE  A notarytool keychain profile (see README, "Signing & notarizing").
#                   With it the app is notarized and stapled, so it opens with no warning.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
APP=build/Blink.app
ZIP="build/Blink-$VERSION.zip"

scripts/build-app.sh release

if [ -n "${SIGN_IDENTITY:-}" ]; then
  echo "Signing with: $SIGN_IDENTITY"
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
  codesign --verify --strict --verbose=2 "$APP"

  if [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "Submitting to Apple for notarization (usually 1-5 minutes)…"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    spctl --assess --type execute --verbose=2 "$APP"
  else
    echo "NOTARY_PROFILE not set: signed but NOT notarized. Users will still see a warning."
  fi
else
  echo "SIGN_IDENTITY not set: ad-hoc signed build. Users will see a Gatekeeper warning."
fi

# Zip the final (stapled) app. ditto keeps the code signature intact; plain `zip` can break it.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP"
echo "Release archive: $ZIP"
