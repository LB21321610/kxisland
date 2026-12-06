#!/usr/bin/env python3
"""Measures snapshots from measure-screens.sh. Usage:
    python3 tools/dev/measure-screens.py <dir> [<dir> ...]

Files are <w>x<h>-<tab>.png: the open notch window, 1280x420 px (2 px per pt),
640x210 pt. Per file prints, in pt:
  gap      selected tab capsule's right edge -> left edge of the centre block
           (block is <w> pt wide, centred; negative = capsule under the block)
  icons    last tab icon's right edge (brightness > 60)
  content  bottom of the lowest bright pixel row below the header
  black    bottom of the opaque black notch (centre column)
  room     black - 12 (bottom padding) - content
  win      210 - black: room left before the window's bottom edge clips the
           notch (the black grows with its content; < 0 = cut off)
"""
import re
import sys
from pathlib import Path

from PIL import Image

PX = 2


def bright(p):
    return p[3] == 255 and p[0] + p[1] + p[2]


def measure(path, w, h):
    im = Image.open(path).convert("RGBA")
    W, H = im.size
    px = im.load()
    header_bottom = max(24, h) * PX
    block_left = W // 2 - w * PX // 2

    def last_col(threshold):
        last = None
        for x in range(0, block_left + 40):
            for y in range(0, header_bottom):
                p = px[x, y]
                if p[3] == 255 and p[0] + p[1] + p[2] > threshold:
                    last = x
                    break
        return last

    # Capsule (selected tab background) is dark grey (sum ~ 50-100), icons white.
    capsule = last_col(25)
    icons = last_col(60)

    # Opaque black bottom at the centre column.
    black = None
    for y in range(H - 1, -1, -1):
        if px[W // 2, y][3] == 255:
            black = y + 1
            break

    # Lowest row below the header with any bright pixel (skip rounded edges).
    content = None
    for y in range(H - 1, header_bottom, -1):
        if y >= (black or H):
            continue
        if any(
            px[x, y][3] == 255 and px[x, y][0] + px[x, y][1] + px[x, y][2] > 60
            for x in range(80, W - 80, 1)
        ):
            content = y + 1
            break

    def pt(v):
        return None if v is None else v / PX

    gap = None if capsule is None else (block_left - (capsule + 1)) / PX
    room = None
    if content is not None and black is not None:
        room = (black - content) / PX - 12
    return dict(gap=gap, icons=pt(icons + 1 if icons is not None else None),
                content=pt(content), black=pt(black), room=room,
                win=None if black is None else 210 - black / PX)


def main():
    rows = []
    for d in sys.argv[1:]:
        for f in sorted(Path(d).glob("*.png")):
            m = re.match(r"(\d+)x(\d+)-(\w+)\.png", f.name)
            if not m:
                continue
            w, h, tab = int(m[1]), int(m[2]), m[3]
            rows.append((Path(d).name, tab, w, h, measure(f, w, h)))
    rows.sort(key=lambda r: (r[0], r[1], r[2], r[3]))
    print("set\ttab\tw\th\tgap\ticons\tcontent\tblack\troom\twin")
    for s, tab, w, h, m in rows:
        print("\t".join(str(v) for v in (s, tab, w, h, m["gap"], m["icons"], m["content"], m["black"], m["room"], m["win"])))


if __name__ == "__main__":
    main()
