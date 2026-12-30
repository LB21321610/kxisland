#!/bin/bash
# What the buddy hears of Codex at work: tool calls in a session log, and following one
# that grows. No app, no network, no real session. Usage: bash tools/dev/codex-step-tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -o "$out/tests" "$here/main.swift" \
    "$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland/CodexStepWatcher.swift"
"$out/tests" "$out"
