#!/bin/bash
# Snapshots the open notch for simulated screen sizes (Debug build only; needs
# the `notch:` debug command). Usage:
#   bash tools/dev/measure-screens.sh <out-dir> [tabs] [widths] [heights]
# Defaults: tabs "weather claude usage", widths "170 185 200 215 230 245 260",
# heights "24 32 38 45". Writes <out-dir>/<w>x<h>-<tab>.png (the open notch
# window, 1280x420 px = 640x210 pt), then resets the override.
# Measure with: python3 tools/dev/measure-screens.py <out-dir>
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
POST="$HERE/.out/post"
OUT="${1:?out dir}"
TABS="${2:-weather claude usage}"
WIDTHS="${3:-170 185 200 215 230 245 260}"
HEIGHTS="${4:-24 32 38 45}"
mkdir -p "$OUT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for w in $WIDTHS; do
  for h in $HEIGHTS; do
    "$POST" "notch:${w}x${h}"; sleep 1.2
    "$POST" open; sleep 1.5
    for tab in $TABS; do
      "$POST" "tab:$tab"; sleep 1.5
      rm -rf "$TMP"/*
      "$POST" "snapshot:$TMP"; sleep 1.2
      # The open notch window is the 1280x420 one.
      for f in "$TMP"/window-*.png; do
        if [ "$(sips -g pixelWidth -g pixelHeight "$f" | awk '/pixel/{printf "%s ", $2}')" = "1280 420 " ]; then
          cp "$f" "$OUT/${w}x${h}-${tab}.png"
        fi
      done
      [ -f "$OUT/${w}x${h}-${tab}.png" ] || echo "missing ${w}x${h}-${tab}" >&2
    done
  done
done
"$POST" notch:reset; sleep 1
"$POST" open; sleep 1; "$POST" tab:home
echo "done: $(ls "$OUT" | wc -l | tr -d ' ') files in $OUT"
