#!/bin/bash
# Compiles the small helper tools into tools/dev/.out/
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/.out"; mkdir -p "$OUT"
for t in post wins wr screens; do xcrun swiftc -O "$HERE/$t.swift" -o "$OUT/$t"; done
echo "built: $(ls "$OUT")"
