#!/bin/bash
# Packages the Release app (tools/dev/package.sh) and installs it over
# /Applications/kxisland.app: quit the running copy, replace, open, check.
# usage: install.sh               build, package, install
#        SKIP_BUILD=1 install.sh  reuse the last Release build
# Builds are signed with the fixed kxisland identity (see package.sh), so macOS
# permissions and the Keychain grant survive reinstalling. The first install
# after the switch from ad-hoc (2026-12-11) asks for them once more.
# A KX_SIGN_ID=- (ad-hoc) build loses them on every install.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DEST="/Applications/kxisland.app"
BUNDLE_ID="theboringteam.boringnotch"
OLD="/Applications/Boring Notch.app"  # the app's name until 2026-12-27
RUNNING="(kxisland.app/Contents/MacOS/kxisland|Boring Notch.app/Contents/MacOS/Boring Notch)"

DMG="$(bash "$ROOT/tools/dev/package.sh" | tail -1)"
[ -f "$DMG" ] || { echo "package.sh did not produce a DMG"; exit 1; }
echo "package: $DMG"

MNT="$(mktemp -d)"
cleanup() { hdiutil detach "$MNT" >/dev/null 2>&1 || true; rmdir "$MNT" 2>/dev/null || true; }
trap cleanup EXIT
hdiutil attach -nobrowse -readonly -mountpoint "$MNT" "$DMG" >/dev/null
SRC="$MNT/kxisland.app"
[ -d "$SRC" ] || { echo "no kxisland.app in $DMG"; exit 1; }

# Quit whichever copy is running (installed or a dev build share the bundle id).
osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
for _ in $(seq 1 20); do
  pgrep -f "$RUNNING" >/dev/null || break
  sleep 0.5
done
if pgrep -f "$RUNNING" >/dev/null; then
  echo "kxisland is still running; quit it and run again"; exit 1
fi

# Copy first, then swap, so a failed copy leaves the old one. The copy is
# staged in build/ (same volume, so the move is a rename; excluded from
# Spotlight). Staging it as "$DEST.new" made Spotlight index the half-copied
# folder under that name and keep it after the rename, so the app stopped
# showing up in Spotlight search (2026-12-06).
STAGE="$ROOT/build/install-staging"
rm -rf "$STAGE" "$DEST.new"
mkdir -p "$STAGE"
ditto "$SRC" "$STAGE/kxisland.app"
rm -rf "$DEST"
mv "$STAGE/kxisland.app" "$DEST"
rmdir "$STAGE"

codesign --verify --deep --strict "$DEST"
want="$(shasum -a 256 "$SRC/Contents/MacOS/kxisland" | cut -d' ' -f1)"
got="$(shasum -a 256 "$DEST/Contents/MacOS/kxisland" | cut -d' ' -f1)"
[ "$want" = "$got" ] || { echo "installed binary differs from the package"; exit 1; }

open "$DEST"
for _ in $(seq 1 20); do
  pgrep -f "^$DEST/Contents/MacOS/kxisland" >/dev/null && break
  sleep 0.5
done
pgrep -f "^$DEST/Contents/MacOS/kxisland" >/dev/null || { echo "installed app did not start"; exit 1; }

# Remove our copy under the old name (two apps with one bundle id); an official
# Boring Notch has no "-kx." in its version and is left alone.
if [[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$OLD/Contents/Info.plist" 2>/dev/null)" == *-kx.* ]]; then
  rm -rf "$OLD"
  echo "removed: $OLD"
fi

spotlight="not indexed as an app yet (search may miss it for a while)"
for _ in $(seq 1 20); do
  if [ "$(mdls -raw -name kMDItemContentType "$DEST" 2>/dev/null)" = "com.apple.application-bundle" ]; then
    spotlight="OK"; break
  fi
  sleep 1
done

echo "installed: $DEST (binary ${got:0:12}, signature OK, running)"
echo "spotlight: $spotlight"
case "$DMG" in *-dirty.dmg)
  echo "note: built from uncommitted changes; after committing run SKIP_BUILD=1 tools/dev/package.sh for a clean-named DMG";;
esac
echo "signed by: $(codesign -dvv "$DEST" 2>&1 | sed -n 's/^Authority=//p' | head -1)"
