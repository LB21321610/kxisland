#!/bin/bash
# Builds the Release app (ad-hoc signed, with bundled OpenIslandHooks) and packs it into a DMG.
# Hardened runtime is off: with ad-hoc signing, library validation rejects the embedded
# frameworks (no Team ID) and the app dies at launch. It is only needed for notarization.
# usage: package.sh            -> build/dist/kxisland-<version>-<commit>.dmg
#        SKIP_BUILD=1 package.sh  reuse the last Release build
#        KX_N=5 package.sh        release build: version 2.7.3-kx.5, build 271.5 (used by release.sh)
# Versions: Sparkle compares CFBundleVersion. A release is <build>.<N>; a local build sits
# between the last release tag L and the next one: <build>.<L>.<commit count>, so the
# updater offers it the next release but never the one it was built after.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DATA="$ROOT/build/ReleaseData"
APP="$DATA/Build/Products/Release/Boring Notch.app"
DIST="$ROOT/build/dist"

PBX="$ROOT/upstream/boring.notch/boringNotch.xcodeproj/project.pbxproj"
BASE_VERSION=$(grep -m1 'MARKETING_VERSION = ' "$PBX" | sed 's/.*= *//; s/;.*//')
BASE_BUILD=$(grep -m1 'CURRENT_PROJECT_VERSION = ' "$PBX" | sed 's/.*= *//; s/;.*//')
if [ -n "${KX_N:-}" ]; then
  [[ "$KX_N" =~ ^[0-9]+$ ]] || { echo "KX_N must be a number"; exit 1; }
  APP_VERSION="$BASE_VERSION-kx.$KX_N"; APP_BUILD="$BASE_BUILD.$KX_N"
else
  LAST_N=$(git -C "$ROOT" tag -l "v$BASE_VERSION-kx.*" | sed "s/^v$BASE_VERSION-kx\.//" | { grep -E '^[0-9]+$' || true; } | sort -n | tail -1)
  LAST_N=${LAST_N:-0}
  COUNT=$(git -C "$ROOT" rev-list --count HEAD)
  APP_VERSION="$BASE_VERSION-kx.$LAST_N+$COUNT"; APP_BUILD="$BASE_BUILD.$LAST_N.$COUNT"
fi

if [ "${SKIP_BUILD:-0}" != 1 ]; then
  (cd "$ROOT/upstream/boring.notch" && xcodebuild -project boringNotch.xcodeproj -scheme boringNotch \
    -configuration Release -destination 'platform=macOS' -derivedDataPath "$DATA" \
    MARKETING_VERSION="$APP_VERSION" CURRENT_PROJECT_VERSION="$APP_BUILD" \
    CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" ENABLE_HARDENED_RUNTIME=NO build) > "$ROOT/build/release-build.log" 2>&1 \
    || { echo "Release build failed; see build/release-build.log"; exit 1; }
fi

[ -x "$APP/Contents/Helpers/OpenIslandHooks" ] || { echo "missing bundled OpenIslandHooks"; exit 1; }
codesign --verify --deep --strict "$APP"
if codesign -dv "$APP" 2>&1 | grep -q "runtime"; then echo "hardened runtime still on; app will not launch ad-hoc"; exit 1; fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILT=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
if [ -n "${KX_N:-}" ] && [ "$BUILT" != "$APP_BUILD" ]; then
  echo "built app has CFBundleVersion $BUILT, expected $APP_BUILD (rebuild without SKIP_BUILD)"; exit 1
fi
COMMIT=$(git -C "$ROOT" rev-parse --short HEAD)
[ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ] || COMMIT="$COMMIT-dirty"
NAME="kxisland-$VERSION-$COMMIT"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Boring Notch.app"
ln -s /Applications "$STAGE/Applications"

mkdir -p "$DIST"
rm -f "$DIST/$NAME.dmg"
hdiutil create -volname "kxisland" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DIST/$NAME.dmg" >/dev/null
hdiutil verify "$DIST/$NAME.dmg" >/dev/null
echo "$DIST/$NAME.dmg"
