#!/bin/bash
# Quota source tests: reading each service's answer, addresses, amounts, and the
# requests themselves against a pretend site on this Mac. No app, no Internet,
# no real key. Usage: bash tools/dev/quota-tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source="$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland"
out="$(mktemp -d)"
server=""
trap '[ -z "$server" ] || kill "$server" 2>/dev/null; rm -rf "$out"' EXIT
# Only the usage types of OpenIslandCore, as a small module of the same name.
swiftc -swift-version 5 -parse-as-library -emit-library -static -emit-module -module-name OpenIslandCore \
  -emit-module-path "$out/OpenIslandCore.swiftmodule" -o "$out/libOpenIslandCore.a" \
  "$here/../../../upstream/open-vibe-island/Sources/OpenIslandCore/ClaudeUsage.swift"
swiftc -swift-version 5 -I "$out" -L "$out" -lOpenIslandCore -o "$out/tests" "$here/main.swift" "$here/merge.swift" "$source/QuotaSourceCatalog.swift" "$source/QuotaSourceData.swift" \
  "$source/QuotaSourceServices.swift" "$source/QuotaSourceLocal.swift" "$source/QuotaSourceClient.swift" "$source/QuotaShown.swift" \
  "$source/ClaudeUsageScreenParser.swift" "$source/ClaudeQuotaMerge.swift" "$source/ClaudeQuotaForecast.swift"
python3 "$here/server.py" "$out/ports" & server=$!; disown
for _ in $(seq 1 50); do [ -s "$out/ports" ] && break; sleep 0.1; done
"$out/tests" $(cat "$out/ports")

# The account's answer. ClaudeQuotaAccountFetcher needs the usage types of
# OpenIslandCore: a small module of the same name.
swiftc -swift-version 5 -parse-as-library -emit-library -static -emit-module -module-name OpenIslandCore \
  -emit-module-path "$out/OpenIslandCore.swiftmodule" -o "$out/libOpenIslandCore.a" \
  "$here/../../../upstream/open-vibe-island/Sources/OpenIslandCore/ClaudeUsage.swift"
swiftc -swift-version 5 -suppress-warnings -parse-as-library -I "$out" -L "$out" -lOpenIslandCore -o "$out/extra-usage" "$here/extra-usage.swift" \
  "$source/ClaudeQuotaAccountFetcher.swift" "$source/ClaudeCodeLookup.swift" "$source/ClaudePlanCatalog.swift" "$source/KeychainPrompts.swift" \
  "$source/QuotaSourceCatalog.swift" "$source/QuotaSourceData.swift" "$source/QuotaSourceServices.swift" \
  "$source/QuotaSourceLocal.swift" "$source/QuotaSourceClient.swift" "$source/QuotaShown.swift"
"$out/extra-usage"
