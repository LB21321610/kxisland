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
swiftc -swift-version 5 -o "$out/tests" "$here/main.swift" "$source/QuotaSourceCatalog.swift" "$source/QuotaSourceData.swift" \
  "$source/QuotaSourceServices.swift" "$source/QuotaSourceLocal.swift" "$source/QuotaSourceClient.swift" "$source/QuotaShown.swift" \
  "$source/ClaudeUsageScreenParser.swift"
python3 "$here/server.py" "$out/ports" & server=$!; disown
for _ in $(seq 1 50); do [ -s "$out/ports" ] && break; sleep 0.1; done
"$out/tests" $(cat "$out/ports")
