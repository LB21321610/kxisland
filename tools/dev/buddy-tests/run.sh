#!/bin/bash
# The notch buddy: which act comes when (weather, time, battery, idle, music, work),
# what its eyes do, and how it finds the beat. No app, no network. Usage: bash tools/dev/buddy-tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -o "$out/tests" "$here/main.swift" \
    "$app/Mascot/BuddyActs.swift" "$app/Mascot/BuddyGaze.swift" "$app/Mascot/BuddyBeat.swift" \
    "$app/Mascot/BuddyMedals.swift" "$app/Mascot/BuddyMedalStore.swift" \
    "$app/WeatherClient.swift" "$app/WeatherAlertRules.swift" "$app/WeatherOfficialAlerts.swift"
"$out/tests" "$app/Mascot"
