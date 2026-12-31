#!/bin/bash
# Builds the Release app (with bundled OpenIslandHooks), signs it with the fixed kxisland
# identity and packs it into a DMG.
# Signing: xcodebuild signs ad-hoc, then every nested piece and the app are re-signed, inside
# out, with the self-signed "kxisland Code Signing" certificate (pinned by its SHA-1 below).
# The designated requirement is then "bundle id + this certificate" instead of the binary's
# hash, so macOS keeps permissions (audio recording, Accessibility, Bluetooth, Keychain
# grants) across updates. The certificate and key live in the login keychain; a backup was
# made on 2026-12-11. KX_SIGN_ID=- builds ad-hoc (for a Mac without the key; never release it).
# KX_SIGN_ID=<SHA-1> signs with another code signing identity in the keychain (a name is not
# accepted: the checks below need the hash).
# Hardened runtime stays off on the app: without a Team ID, library validation rejects the
# embedded frameworks and the app dies at launch. It is only needed for notarization.
# usage: package.sh            -> build/dist/kxisland-<version>-<commit>.dmg
#        SKIP_BUILD=1 package.sh  reuse the last Release build
#        KX_N=5 package.sh        release build: version 2.7.3-kx.5, build 271.5 (used by release.sh)
#        KX_N=5.1 package.sh      small release after kx.5: version 2.7.3-kx.5.1, build 271.5.1
# Versions: Sparkle compares CFBundleVersion. A release is <build>.<N>; a local build sits
# between the last release tag L and the next one: <build>.<L>.<commit count>, so the
# updater offers it the next release but never the one it was built after. A small release
# <build>.<L>.1 is older than any local build made after L, so those wait for L + 1.
set -euo pipefail
# stdout carries only the DMG's path: install.sh and release.sh capture it, and would swallow
# an error message. Everything else (messages, codesign's output) goes to stderr.
exec 3>&1 1>&2
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DATA="$ROOT/build/ReleaseData"
APP="$DATA/Build/Products/Release/kxisland.app"
DIST="$ROOT/build/dist"

PBX="$ROOT/upstream/boring.notch/boringNotch.xcodeproj/project.pbxproj"
BASE_VERSION=$(grep -m1 'MARKETING_VERSION = ' "$PBX" | sed 's/.*= *//; s/;.*//')
BASE_BUILD=$(grep -m1 'CURRENT_PROJECT_VERSION = ' "$PBX" | sed 's/.*= *//; s/;.*//')
if [ -n "${KX_N:-}" ]; then
  [[ "$KX_N" =~ ^[0-9]+(\.[0-9]+)?$ ]] || { echo "KX_N must be a number, or one like 5.1"; exit 1; }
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

SIGN_ID="${KX_SIGN_ID:-8C89D1A4ACA4B40599AAE45D0D912D5BF507CC92}"  # "kxisland Code Signing"
if [ "$SIGN_ID" != "-" ]; then
  [[ "$SIGN_ID" =~ ^[0-9A-Fa-f]{40}$ ]] \
    || { echo "KX_SIGN_ID must be a certificate's SHA-1 (security find-identity -p codesigning) or -"; exit 1; }
  SIGN_ID="$(tr 'a-f' 'A-F' <<<"$SIGN_ID")"
  # (outputs go through variables: with pipefail, grep -q closing the pipe early fails it)
  ids="$(security find-identity -p codesigning)"
  # The certificate's name, from the line `N) <SHA-1> "<name>" ...`.
  SIGN_NAME="$(awk -v id="$SIGN_ID" 'index($0, id) { s = $0; sub(/^[^"]*"/, "", s); sub(/".*$/, "", s); print s; exit }' <<<"$ids")"
  [ -n "$SIGN_NAME" ] \
    || { echo "signing identity $SIGN_ID not in the keychain (restore the backup, or KX_SIGN_ID=- for ad-hoc)"; exit 1; }
  # Smaller, before signing: the app is arm64 only, so the frameworks' x86_64 halves never run,
  # and local symbols are only for reading crash logs (the dSYM has them).
  while IFS= read -r f; do
    [[ "$(file -b "$f")" == *Mach-O* ]] || continue
    if [ "$(lipo -archs "$f")" != arm64 ]; then
      lipo "$f" -thin arm64 -output "$f.thin"; chmod "$(stat -f %Lp "$f")" "$f.thin"; mv "$f.thin" "$f"
    fi
    strip -x "$f" 2>&1 | { grep -v 'will invalidate the code signature' || true; }
  done < <(find "$APP" -type f -perm +111)
  # Nested code first, deepest path first; keep each piece's identifier, entitlements and
  # flags (Sparkle's helpers keep their hardened runtime, the app keeps it off).
  find "$APP/Contents" \( -type d \( -name '*.framework' -o -name '*.xpc' -o -name '*.app' \) \) -o \
       \( -type f -perm +111 \( -path '*/Contents/Helpers/*' -o -path '*/Contents/Resources/*' \
                                -o -path '*/Sparkle.framework/Versions/*/Autoupdate' \) \) \
    | awk -F/ '{ print NF "\t" $0 }' | sort -rn | cut -f2- \
    | while IFS= read -r p; do
        [ -d "$p" ] || [[ "$(file -b "$p")" == *Mach-O* ]] || continue  # skip scripts
        codesign --force --sign "$SIGN_ID" --timestamp=none --preserve-metadata=identifier,entitlements,flags "$p" 2>&1 \
          | { grep -v 'replacing existing signature' || true; }
      done
  codesign --force --sign "$SIGN_ID" --timestamp=none --preserve-metadata=identifier,entitlements,flags "$APP" 2>&1 \
    | { grep -v 'replacing existing signature' || true; }
  # Every Mach-O file must now carry this certificate, and the app's requirement must name it.
  while IFS= read -r f; do
    [[ "$(file -b "$f")" == *Mach-O* ]] || continue
    sig="$(codesign -dvv "$f" 2>&1)"
    grep -qxF "Authority=$SIGN_NAME" <<<"$sig" || { echo "not signed with \"$SIGN_NAME\": $f"; exit 1; }
  done < <(find "$APP" -type f -perm +111)
  req="$(codesign -d -r- "$APP" 2>&1)"
  grep -qi "certificate leaf = H\"$SIGN_ID\"" <<<"$req" \
    || { echo "app's designated requirement does not name $SIGN_ID"; exit 1; }
fi
codesign --verify --deep --strict "$APP"
sig="$(codesign -dv "$APP" 2>&1)"  # (a variable: see the pipefail note above)
if grep -q "runtime" <<<"$sig"; then echo "hardened runtime still on; app will not launch ad-hoc"; exit 1; fi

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
ditto "$APP" "$STAGE/kxisland.app"
# An incremental build keeps the bundle folder's old date, and macOS goes on
# showing the cached icon of an app whose date has not changed.
touch "$STAGE/kxisland.app"
ln -s /Applications "$STAGE/Applications"

mkdir -p "$DIST"
rm -f "$DIST/$NAME.dmg"
hdiutil create -volname "kxisland" -srcfolder "$STAGE" -fs HFS+ -format ULMO -ov "$DIST/$NAME.dmg" >/dev/null
hdiutil verify "$DIST/$NAME.dmg" >/dev/null
# The next build overwrites the dSYM, so a release keeps its own.
[ -z "${KX_N:-}" ] || ditto -c -k --keepParent "$APP.dSYM" "$DIST/$NAME.dSYM.zip"
echo "$DIST/$NAME.dmg" >&3
