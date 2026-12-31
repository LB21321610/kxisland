#!/bin/bash
# The notch buddy: which act comes when (weather, time, battery, idle, music, work),
# what its eyes do, how it finds the beat, its medals, its skins, the days together and what it has on. No app, no network. Usage: bash tools/dev/buddy-tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -o "$out/tests" "$here/main.swift" \
    "$app/Mascot/BuddyActs.swift" "$app/Mascot/BuddyGaze.swift" "$app/Mascot/BuddyBeat.swift" \
    "$app/Mascot/BuddyMedals.swift" "$app/Mascot/BuddyMedalStore.swift" \
    "$app/Mascot/BuddySkins.swift" "$app/Mascot/BuddySkinStore.swift" \
    "$app/Mascot/BuddyOutfit.swift" "$app/Mascot/BuddyOutfitStore.swift" "$app/Mascot/BuddyOutfitFigure.swift" "$app/Mascot/NotchBuddyFigure.swift" "$app/Mascot/NotchBuddyReels.swift" \
    "$app/WeatherClient.swift" "$app/WeatherAlertRules.swift" "$app/WeatherOfficialAlerts.swift"
# Next to the program, where Bundle.main looks for them.
cp "$app"/Mascot/{buddy,gem}_*.{png,json} "$out"
"$out/tests" "$app/Mascot"
