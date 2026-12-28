#!/bin/bash
# Score logic tests on saved ESPN and Tencent answers: reading, days, order, closed notch,
# request times, news. No network, no app. Usage: bash tools/dev/sports-tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source="$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
cat > "$out/AppLanguage.swift" <<'SWIFT'
import Foundation
enum AppLanguage: String { case english = "en", chinese = "zh-Hans"; static var current: AppLanguage = .english }
SWIFT
swiftc -swift-version 5 -o "$out/tests" "$out/AppLanguage.swift" "$here/main.swift" \
  "$source/SportsData.swift" "$source/SportsESPN.swift" "$source/SportsRules.swift" "$source/SportsText.swift" \
  "$source/SportsSource.swift" "$source/SportsTencent.swift" "$source/SportsGameLinks.swift" "$source/SportsLinkPack.swift"
cp "$source/sports-leagues.json" "$source/sports-tencent.json" "$out/" # read as the app reads its bundle
"$out/tests" "$here/samples" "$source/sports-leagues.json"
