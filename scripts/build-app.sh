#!/bin/zsh
# Generate, build and sign build/tapboard.app as it is released (docs/RELEASE.md).
#
#   scripts/build-app.sh                                  sign with "Developer ID Application"
#                                                         (secure timestamp), as released
#   IDENTITY="Apple Development" scripts/build-app.sh     development certificate
#   IDENTITY=- scripts/build-app.sh                       ad-hoc (local smoke test, no account)
#
# VERSION (default: git describe) sets CFBundleShortVersionString; CFBundleVersion is the commit
# count, which is what Sparkle compares. SPARKLE_PUBLIC_KEY (default: the value in project.yml) is
# stamped into SUPublicEDKey; a release refuses to build without it (scripts/release-app.sh).
# Packages are cloned into build/SourcePackages, so Sparkle's tools sit at
# build/SourcePackages/artifacts/sparkle/Sparkle/bin. The unsigned intermediate in build/products is
# removed after assembly, so Launch Services never picks it as "tapboard".
set -euo pipefail

REPO="${0:A:h:h}"
OUT="$REPO/build/tapboard.app"
PRODUCTS="$REPO/build/products"
IDENTITY="${IDENTITY:-Developer ID Application}"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
VERSION="${VERSION:-$(git -C "$REPO" describe --tags --always --dirty 2>/dev/null || echo dev)}"
SHORT="$(print -r -- "${VERSION#v}" | grep -oE '^[0-9]+(\.[0-9]+){0,2}' || echo 0.0.0)"
BUILDNUM="$(git -C "$REPO" rev-list --count HEAD 2>/dev/null || echo 1)"

say() { echo "build-app: $*" >&2; }

cd "$REPO"

say "generate the Xcode project"
xcodegen generate --quiet

say "build tapboard $VERSION (arm64, Release)"
/bin/rm -rf "${PRODUCTS:?}"
xcodebuild -project tapboard.xcodeproj -scheme tapboard -configuration Release \
  -destination 'generic/platform=macOS' \
  -clonedSourcePackagesDirPath "$REPO/build/SourcePackages" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO \
  CONFIGURATION_BUILD_DIR="$PRODUCTS" \
  ${SPARKLE_PUBLIC_KEY:+SPARKLE_PUBLIC_KEY="$SPARKLE_PUBLIC_KEY"} \
  build >/dev/null

say "assemble $OUT"
/bin/rm -rf "${OUT:?}"
mkdir -p "$REPO/build"
/bin/cp -Rf "$PRODUCTS/tapboard.app" "$OUT"
"$LSREGISTER" -u "$PRODUCTS/tapboard.app" 2>/dev/null || true
/bin/rm -rf "${PRODUCTS:?}/tapboard.app" "${PRODUCTS:?}/tapboard.app.dSYM"

# Stamp the version the release is cut for (project.yml carries only a placeholder).
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $SHORT" "$OUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILDNUM" "$OUT/Contents/Info.plist"

say "sign with \"$IDENTITY\""
"$REPO/scripts/sign-app.sh" "$OUT" "$IDENTITY"

key=$(/usr/libexec/PlistBuddy -c "Print :SUPublicEDKey" "$OUT/Contents/Info.plist" 2>/dev/null || true)
say "ok: $OUT ($SHORT build $BUILDNUM, updates ${key:+signed with key ${key[1,8]}…}${key:-off: no SUPublicEDKey})"
codesign -dv "$OUT" 2>&1 | grep -E '^(Identifier|TeamIdentifier|Authority=Developer ID|Signature)' || true
