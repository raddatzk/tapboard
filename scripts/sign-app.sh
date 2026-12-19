#!/bin/zsh
# Sign tapboard.app inside-out with the hardened runtime: Sparkle's helpers, the framework, then the
# app. The hardened runtime's library validation only loads frameworks signed by the same team, so
# Sparkle (signed by its own project) must be re-signed with ours. Used by `make sign` and
# scripts/build-app.sh.
#
#   scripts/sign-app.sh APP [IDENTITY]     IDENTITY defaults to "Developer ID Application"
#
# A Developer ID signature gets a secure timestamp (notarization needs it); other identities skip
# the network round trip.
set -euo pipefail

APP="${1:?usage: sign-app.sh APP [IDENTITY]}"
IDENTITY="${2:-Developer ID Application}"
BUNDLE_ID="me.raddatz.tapboard"
TS=--timestamp=none
[[ "$IDENTITY" == Developer\ ID* ]] && TS=--timestamp

sign() { codesign --force --options runtime "$TS" --sign "$IDENTITY" "$@"; }

# Sparkle 2 (CONCEPT.md "Distribution"), as its documentation orders it: the XPC services, the
# installer helper and the updater app, then the framework.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
if [[ -d "$SPARKLE" ]]; then
  B="$SPARKLE/Versions/B"
  [[ -d "$B/XPCServices/Installer.xpc" ]] && sign "$B/XPCServices/Installer.xpc"
  [[ -d "$B/XPCServices/Downloader.xpc" ]] && sign --preserve-metadata=entitlements "$B/XPCServices/Downloader.xpc"
  sign "$B/Autoupdate"
  sign "$B/Updater.app"
  sign "$SPARKLE"
fi
# Anything else embedded (there is nothing else today: the Swift package links statically).
for item in "$APP"/Contents/Frameworks/*(N); do
  [[ "$item" == "$SPARKLE" ]] || sign "$item"
done
sign --identifier "$BUNDLE_ID" "$APP"
codesign --verify --strict --deep "$APP"
