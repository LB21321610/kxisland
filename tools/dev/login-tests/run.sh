#!/bin/bash
# Finding Claude Code and its login: the Keychain account name, the login file,
# and `claude` on a PATH set in .zprofile or .zshrc (pretend homes; the real
# Keychain and login are not touched). Usage: bash tools/dev/login-tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source="$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -o "$out/tests" "$here/main.swift" "$source/ClaudeCodeLookup.swift" \
  "$source/QuotaSourceCatalog.swift" "$source/QuotaSourceData.swift" "$source/QuotaSourceServices.swift" \
  "$source/QuotaSourceLocal.swift" "$source/QuotaSourceClient.swift" "$source/QuotaShown.swift"
"$out/tests" "$out"
