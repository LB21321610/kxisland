#!/bin/bash
# Builds the Release app (ad-hoc signed, with bundled OpenIslandHooks) and packs it into a DMG.
# Hardened runtime is off: with ad-hoc signing, library validation rejects the embedded
# frameworks (no Team ID) and the app dies at launch. It is only needed for notarization.
# usage: package.sh            -> build/dist/kxisland-<version>-<commit>.dmg
#        SKIP_BUILD=1 package.sh  reuse the last Release build
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DATA="$ROOT/build/ReleaseData"
APP="$DATA/Build/Products/Release/Boring Notch.app"
DIST="$ROOT/build/dist"

if [ "${SKIP_BUILD:-0}" != 1 ]; then
  (cd "$ROOT/upstream/boring.notch" && xcodebuild -project boringNotch.xcodeproj -scheme boringNotch \
    -configuration Release -destination 'platform=macOS' -derivedDataPath "$DATA" \
    CODE_SIGN_IDENTITY="-" CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM="" ENABLE_HARDENED_RUNTIME=NO build) > "$ROOT/build/release-build.log" 2>&1 \
    || { echo "Release build failed; see build/release-build.log"; exit 1; }
fi

[ -x "$APP/Contents/Helpers/OpenIslandHooks" ] || { echo "missing bundled OpenIslandHooks"; exit 1; }
codesign --verify --deep --strict "$APP"
if codesign -dv "$APP" 2>&1 | grep -q "runtime"; then echo "hardened runtime still on; app will not launch ad-hoc"; exit 1; fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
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
