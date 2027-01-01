#!/usr/bin/env python3
"""Writes site/js/strings.js: the app's own texts, as far as the page's scripts mention them."""
import json, pathlib

root = pathlib.Path(__file__).resolve().parents[2]
strings = json.loads((root / "upstream/boring.notch/boringNotch/Localizable.xcstrings").read_text())["strings"]
code = "\n".join(p.read_text() for p in (root / "site/js").rglob("*.js") if p.name != "strings.js")
def is_mentioned(key):
    """As a literal of its own, in any of JavaScript's quotes."""
    return key.startswith("settings.summary.") or any(f"{q}{key.replace(q, chr(92) + q)}{q}" in code for q in "'\"`")

def value(key, language):
    return strings.get(key, {}).get("localizations", {}).get(language, {}).get("stringUnit", {}).get("value")

keys = sorted(k for k in strings if k and is_mentioned(k))
zh = {k: value(k, "zh-Hans") for k in keys if value(k, "zh-Hans")}
en = {k: value(k, "en") for k in keys if value(k, "en") and value(k, "en") != k}
dump = lambda d: json.dumps(d, ensure_ascii=False, indent=1)
(root / "site/js/strings.js").write_text(f"// Made by site/tools/strings.py from the app's Localizable.xcstrings. Do not edit.\nexport const zh = {dump(zh)};\nexport const en = {dump(en)};\n")
print(len(keys), "texts")
