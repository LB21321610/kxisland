#!/bin/bash
# Publishes the next update to GitHub so installed copies can update themselves (Sparkle).
# Builds the Release app as <version>-kx.<N> (N = last kx tag on GitHub + 1), signs the DMG with
# the Sparkle key in the login keychain, writes a one-item appcast.xml, and creates the GitHub
# Release v<version>-kx.<N> (marked Latest) with both files. The app reads
#   https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml
# It does not push code: commit and push first; the release tag points at origin/main's HEAD.
#
# usage: release.sh <notes.md> [-y]
#   notes.md: release notes shown in the update window and on GitHub (Markdown).
#   -y: publish without asking.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SPARKLE_BIN="$ROOT/build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin"
PBX="$ROOT/upstream/boring.notch/boringNotch.xcodeproj/project.pbxproj"
NOTES="${1:-}"; YES="${2:-}"
[ -f "$NOTES" ] || { echo "usage: release.sh <notes.md> [-y]"; exit 1; }
NOTES="$(cd "$(dirname "$NOTES")" && pwd)/$(basename "$NOTES")"

# 1. Preconditions: clean, on main, pushed, gh logged in, signing key present.
cd "$ROOT"
[ -z "$(git status --porcelain)" ] || { echo "working tree not clean; commit first"; exit 1; }
[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || { echo "not on main"; exit 1; }
git fetch -q origin main --tags
HEAD_SHA=$(git rev-parse HEAD)
[ "$HEAD_SHA" = "$(git rev-parse origin/main)" ] || { echo "HEAD is not origin/main; push first"; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "gh is not logged in"; exit 1; }
[ "${KX_SIGN_ID:-}" != "-" ] || { echo "KX_SIGN_ID=- (ad-hoc) must not be released; releases use the kxisland identity"; exit 1; }
[ -x "$SPARKLE_BIN/sign_update" ] || { echo "missing $SPARKLE_BIN/sign_update (build the Debug app once)"; exit 1; }
REPO=$(git remote get-url origin | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')

# 2. Next N from the tags on GitHub.
BASE_VERSION=$(grep -m1 'MARKETING_VERSION = ' "$PBX" | sed 's/.*= *//; s/;.*//')
BASE_BUILD=$(grep -m1 'CURRENT_PROJECT_VERSION = ' "$PBX" | sed 's/.*= *//; s/;.*//')
LAST_N=$(git ls-remote --tags origin "v$BASE_VERSION-kx.*" | sed -E "s#.*refs/tags/v$BASE_VERSION-kx\.##; s#\^\{\}##" \
  | { grep -E '^[0-9]+$' || true; } | sort -n | tail -1)
N=$(( ${LAST_N:-0} + 1 ))
TAG="v$BASE_VERSION-kx.$N"; SHORT="$BASE_VERSION-kx.$N"; BUILD="$BASE_BUILD.$N"
echo "release: $TAG (CFBundleVersion $BUILD) from ${HEAD_SHA:0:8} to $REPO"

# 3. Build, sign, appcast.
DMG="$(KX_N=$N bash "$ROOT/tools/dev/package.sh" | tail -1)"
[ -f "$DMG" ] || { echo "package.sh did not produce a DMG"; exit 1; }
case "$DMG" in *-dirty.dmg) echo "built a dirty DMG; aborting"; exit 1;; esac
SIG_LINE="$("$SPARKLE_BIN/sign_update" "$DMG")"
SIG=$(echo "$SIG_LINE" | sed -E 's/.*edSignature="([^"]+)".*/\1/')
"$SPARKLE_BIN/sign_update" --verify "$DMG" "$SIG" >/dev/null || { echo "signature does not verify"; exit 1; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
URL="https://github.com/$REPO/releases/download/$TAG/$(basename "$DMG")"
python3 "$ROOT/tools/dev/appcast.py" "$WORK/appcast.xml" "$BUILD" "$SHORT" "$URL" "$SIG_LINE" "$NOTES"
xmllint --noout "$WORK/appcast.xml"
echo "dmg: $DMG"
echo "appcast: $WORK/appcast.xml"

# 4. Publish.
if [ "$YES" != "-y" ]; then
  read -r -p "Publish $TAG to $REPO as the Latest release? [y/N] " ANSWER
  [ "$ANSWER" = y ] || [ "$ANSWER" = Y ] || { echo "not published"; exit 1; }
fi
gh release create "$TAG" "$DMG" "$WORK/appcast.xml" -R "$REPO" --target "$HEAD_SHA" \
  --title "Boring Notch kx version $SHORT" --notes-file "$NOTES" --latest
git fetch -q origin --tags

# 5. Check what is online now.
FEED="https://github.com/$REPO/releases/latest/download/appcast.xml"
curl -fsSL "$FEED" -o "$WORK/online.xml"
cmp -s "$WORK/appcast.xml" "$WORK/online.xml" || { echo "online appcast differs from the one just built"; exit 1; }
curl -fsSL "$URL" -o "$WORK/online.dmg"
[ "$(shasum -a 256 < "$DMG")" = "$(shasum -a 256 < "$WORK/online.dmg")" ] || { echo "online DMG differs"; exit 1; }
"$SPARKLE_BIN/sign_update" --verify "$WORK/online.dmg" "$SIG" >/dev/null || { echo "online DMG signature does not verify"; exit 1; }
echo "published $TAG: feed and DMG online match, signature verifies"
echo "sha256 $(shasum -a 256 < "$DMG" | cut -c1-12)…"
