#!/bin/bash
# Fantasy page tests: reading, request times, and that only harmless GET requests are made.
# No network (a stub answers), no app, no Keychain. Usage: bash tools/dev/fantasy-tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source="$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -D FANTASY_TESTS -o "$out/tests" "$here/main.swift" "$here/links.swift" \
  "$source/FantasyData.swift" "$source/FantasyParser.swift" "$source/FantasyRules.swift" "$source/FantasyClient.swift" "$source/FantasyLinkParser.swift"
"$out/tests" "$here/samples"
