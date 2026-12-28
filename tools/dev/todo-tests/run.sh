#!/bin/bash
# To-do list rules: which reminders show, in what order, their due labels, and the
# list a new one goes to. No Reminders access, no app. Usage: bash tools/dev/todo-tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 5 -o "$out/tests" "$here/main.swift" \
  "$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland/TodoRules.swift"
"$out/tests"
