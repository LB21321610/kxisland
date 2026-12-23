#!/usr/bin/env python3
"""Writes a one-item Sparkle appcast for a signed update archive.

usage: appcast.py <out.xml> <build> <short version> <download url> <sign_update output> <notes.md|-> [min macOS]

<sign_update output> is the line `sign_update <archive>` prints:
  sparkle:edSignature="..." length="..."
Release notes are Markdown-ish plain text; each paragraph becomes <p>, "- " lines become a list,
"---" a line; **bold** and [links](https://...) work.
"""
import html
import re
import sys
from email.utils import formatdate


def inline(text):
    """One line of notes: **bold** and [links](https://...), the rest escaped."""
    text = html.escape(text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", text)
    return re.sub(r"\[([^\]]+)\]\((https://[^)\s]+)\)", r'<a href="\2">\1</a>', text)


def notes_html(path):
    if path == "-":
        return ""
    text = open(path, encoding="utf-8").read().strip()
    parts = []
    for block in re.split(r"\n\s*\n", text):
        lines = [l.rstrip() for l in block.splitlines() if l.strip()]
        if lines == ["---"]:
            parts.append("<hr>")
        elif lines and all(l.lstrip().startswith("- ") for l in lines):
            items = "".join(f"<li>{inline(l.lstrip()[2:])}</li>" for l in lines)
            parts.append(f"<ul>{items}</ul>")
        elif lines and lines[0].startswith("#"):
            parts.append(f"<h3>{inline(lines[0].lstrip('#').strip())}</h3>")
            if lines[1:]:
                parts.append(f"<p>{'<br>'.join(inline(l) for l in lines[1:])}</p>")
        else:
            parts.append(f"<p>{'<br>'.join(inline(l) for l in lines)}</p>")
    return "".join(parts)


def main():
    if len(sys.argv) not in (7, 8):
        sys.exit(__doc__)
    out, build, short, url, sig_line, notes = sys.argv[1:7]
    min_os = sys.argv[7] if len(sys.argv) == 8 else "14.0"
    sig = re.search(r'sparkle:edSignature="([^"]+)"', sig_line)
    length = re.search(r'length="(\d+)"', sig_line)
    if not sig or not length:
        sys.exit("could not read edSignature/length from sign_update output")
    body = notes_html(notes)
    description = f"<description><![CDATA[{body}]]></description>" if body else ""
    xml = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Boring Notch kx version</title>
    <item>
      <title>{html.escape(short)}</title>
      <pubDate>{formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{html.escape(build)}</sparkle:version>
      <sparkle:shortVersionString>{html.escape(short)}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{html.escape(min_os)}</sparkle:minimumSystemVersion>
      {description}
      <enclosure url="{html.escape(url, quote=True)}" sparkle:edSignature="{sig.group(1)}" length="{length.group(1)}" type="application/octet-stream"/>
    </item>
  </channel>
</rss>
"""
    with open(out, "w", encoding="utf-8") as f:
        f.write(xml)


if __name__ == "__main__":
    main()
