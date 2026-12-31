#!/bin/bash
# Publishes the next update to GitHub so installed copies can update themselves (Sparkle).
# Builds the Release app as <version>-kx.<N> (N = last kx tag on GitHub + 1, or KX_N), signs the DMG with
# the Sparkle key in the login keychain, writes a one-item appcast.xml, and creates the GitHub
# Release v<version>-kx.<N> (marked Latest) with both files. The app reads
#   https://github.com/<owner>/<repo>/releases/latest/download/appcast.xml
# It does not push code: commit and push first; the release tag points at origin/main's HEAD.
#
# usage: release.sh <notes.md> [-y]
#   notes.md: release notes shown in the update window and on GitHub (Markdown).
#   -y: publish without asking.
#        KX_N=20 release.sh <notes.md>  skip ahead to kx.20; must be higher than the last kx tag.
#        KX_N=23.1 release.sh <notes.md>  a small release after kx.23; the next one is kx.24 again.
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
  | { grep -E '^[0-9]+(\.[0-9]+)?$' || true; } | sort -V | tail -1)
LAST_N="${LAST_N:-0}"
N="${KX_N:-$(( ${LAST_N%%.*} + 1 ))}"
# Sparkle only offers a higher build number, so an older or used N would reach nobody.
[[ "$N" =~ ^[1-9][0-9]*(\.[1-9][0-9]*)?$ ]] || { echo "KX_N must be a number without leading zeros, or one like 23.1"; exit 1; }
[ "$N" != "$LAST_N" ] && [ "$(printf '%s\n' "$LAST_N" "$N" | sort -V | tail -1)" = "$N" ] \
  || { echo "KX_N=$N is not higher than the last release, kx.$LAST_N"; exit 1; }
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
  --title "kxisland $SHORT" --notes-file "$NOTES" --latest

# 5. Check what is online now. The release exists from here on: running this script again
# would publish the next version, so nothing below may fail without saying that.
not_verified() {
  echo "$TAG IS published, but the check failed: $1"
  echo "Do not run release.sh again (without KX_N it would publish kx.$(( ${N%%.*} + 1 ))). Look at https://github.com/$REPO/releases/tag/$TAG"
  exit 1
}
# "latest" and the CDN can lag behind a new release: up to 10 tries, 15 s apart.
same_online() { # url, local file, download to
  local try
  for try in 1 2 3 4 5 6 7 8 9 10; do
    if curl -fsSL "$1" -o "$3" && cmp -s "$2" "$3"; then return 0; fi
    [ "$try" = 10 ] || { echo "not online yet ($(basename "$2"), try $try of 10)"; sleep 15; }
  done
  return 1
}
git fetch -q origin --tags || echo "could not fetch the new tag; run: git fetch --tags"
FEED="https://github.com/$REPO/releases/latest/download/appcast.xml"
same_online "$FEED" "$WORK/appcast.xml" "$WORK/online.xml" || not_verified "the online appcast is not the one just built"
same_online "$URL" "$DMG" "$WORK/online.dmg" || not_verified "the online DMG is not the one just built"
"$SPARKLE_BIN/sign_update" --verify "$WORK/online.dmg" "$SIG" >/dev/null || not_verified "the online DMG's signature does not verify"
echo "published $TAG: feed and DMG online match, signature verifies"
echo "sha256 $(shasum -a 256 < "$DMG" | cut -c1-12)…"
