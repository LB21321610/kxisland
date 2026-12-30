#!/bin/bash
# Codex cost tests: log lines, the price formula, and compressed archives.
# No app, no network, no real session. Usage: bash tools/dev/cost-tests/run.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
source="$here/../../../upstream/boring.notch/boringNotch/ClaudeIsland"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
cat > "$out/log.jsonl" <<'EOF'
{"timestamp":"2026-12-29T12:00:00.000Z","type":"turn_context","payload":{"model":"gpt-6.2-sol"}}
{"timestamp":"2026-12-29T12:01:00.000Z","type":"token_usage_record","payload":{"response_id":"r","model":"gpt-6.2-sol","session_id":"s","usage":{"input_tokens":42,"cached_input_tokens":10,"output_tokens":1,"cache_write_input_tokens":0}}}
EOF
archives=""
if command -v zstd >/dev/null; then
  mkdir "$out/sessions"
  zstd -q -o "$out/sessions/log.jsonl.zst" "$out/log.jsonl"
  sed 's/"response_id":"r"/"response_id":"last"/; s/"input_tokens":42/"input_tokens":43/' "$out/log.jsonl" > "$out/last.jsonl"
  { cat "$out/log.jsonl"; head -c 70000000 /dev/zero | tr '\0' x; echo; } | zstd -q > "$out/sessions/large.jsonl.zst"
  zstd -q -c "$out/last.jsonl" >> "$out/sessions/large.jsonl.zst"
  zstd -q -o "$out/whole.jsonl.zst" "$out/last.jsonl"
  head -c 60 "$out/whole.jsonl.zst" > "$out/sessions/broken.jsonl.zst"
  archives="$out"
fi
swiftc -swift-version 5 -O -o "$out/tests" \
  "$here/main.swift" \
  "$source/CodexCostScanner.swift" \
  "$source/CodexModelPricing.swift" \
  "$source/CodexZstd.swift" \
  "$source/ClaudeCostScanner.swift" \
  "$source/ClaudeModelPricing.swift" \
  "$source/Zstd/zstddeclib.c"
"$out/tests" ${archives:+"$archives"}
