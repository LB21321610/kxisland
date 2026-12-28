#!/bin/bash
# Seals the rules read by SportsLinkPack.swift into the app's sports-extra.dat.
# usage: run.sh seal <rules.json> <password file>  (a missing password file is made, with a random password)
#        run.sh open <password file>               (prints the rules sealed in the app)
#        run.sh rows <password file> <saved schedule.html>  (what the rules read in it)
# Keep the rules and the password outside the repository. The same password for
# every release: another one closes the rules on every Mac until it is typed in.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source="$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
cat > "$out/AppLanguage.swift" <<'SWIFT'
import Foundation
enum AppLanguage: String { case english = "en", chinese = "zh-Hans"; static var current: AppLanguage = .english }
SWIFT
swiftc -swift-version 5 -o "$out/pack" "$out/AppLanguage.swift" "$here/main.swift" \
  "$source/SportsData.swift" "$source/SportsESPN.swift" "$source/SportsRules.swift" "$source/SportsText.swift" \
  "$source/SportsSource.swift" "$source/SportsTencent.swift" "$source/SportsGameLinks.swift" "$source/SportsLinkPack.swift"
"$out/pack" "$source/sports-extra.dat" "$@"
