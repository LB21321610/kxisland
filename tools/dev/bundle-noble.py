#!/usr/bin/env python3
"""Bundle the parts of @noble/ciphers and @noble/hashes the phone page needs
into one plain script (no modules, no build tools).

Usage: python3 tools/dev/bundle-noble.py <ciphers package dir> <hashes package dir> <out.js>

The package dirs are the `package/` folders of the npm tarballs
(`npm pack --ignore-scripts @noble/ciphers@<v> @noble/hashes@<v>`). Each module
is wrapped in its own function so same-named helpers do not clash; `import`
lines become lookups in the already-loaded modules. Only the simple forms the
noble sources use are handled; anything else stops the script.
"""
import json
import re
import sys
from pathlib import Path

ciphers, hashes, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])

# Dependency order: every module after the ones it imports.
MODULES = [
    ("c/utils", ciphers / "utils.js"),
    ("c/_arx", ciphers / "_arx.js"),
    ("c/_poly1305", ciphers / "_poly1305.js"),
    ("c/chacha", ciphers / "chacha.js"),
    ("h/utils", hashes / "utils.js"),
    ("h/_u64", hashes / "_u64.js"),
    ("h/_md", hashes / "_md.js"),
    ("h/sha2", hashes / "sha2.js"),
    ("h/hmac", hashes / "hmac.js"),
    ("h/hkdf", hashes / "hkdf.js"),
]

IMPORT = re.compile(r"^import \{([^}]*)\} from '\./([\w]+)\.js';\s*$")
EXPORT_DECL = re.compile(r"^export (async function|function|const|class|let) ([\w$]+)")
EXPORT_LIST = re.compile(r"^export \{([^}]*)\};\s*$")


def convert(name, path):
    prefix = name.split("/")[0]
    exported, lines = [], []
    for line in path.read_text().splitlines():
        if line.startswith("import "):
            m = IMPORT.match(line)
            if not m:
                sys.exit(f"{path}: unsupported import: {line}")
            names = [n.strip() for n in m.group(1).split(",") if n.strip()]
            lines.append(f"const {{ {', '.join(names)} }} = __m[{json.dumps(prefix + '/' + m.group(2))}];")
            continue
        if line.startswith("export "):
            m = EXPORT_DECL.match(line)
            if m:
                exported.append(m.group(2))
                lines.append(line[len("export "):])
                continue
            m = EXPORT_LIST.match(line)
            if m:
                exported += [n.strip() for n in m.group(1).split(",") if n.strip()]
                continue
            sys.exit(f"{path}: unsupported export: {line}")
        if line.startswith("//# sourceMappingURL"):
            continue
        lines.append(line)
    body = "\n".join(lines)
    return f"__m[{json.dumps(name)}] = (function () {{\n{body}\nreturn {{ {', '.join(exported)} }};\n}})();\n"


versions = {
    "ciphers": json.loads((ciphers / "package.json").read_text())["version"],
    "hashes": json.loads((hashes / "package.json").read_text())["version"],
}
parts = [
    "/*! Bundled from @noble/ciphers " + versions["ciphers"] + " and @noble/hashes " + versions["hashes"]
    + " (MIT, (c) Paul Miller, https://paulmillr.com/noble/) by tools/dev/bundle-noble.py. Do not edit. */\n",
    "(function () {\n'use strict';\nconst __m = {};\n",
]
parts += [convert(name, path) for name, path in MODULES]
parts.append(
    "window.KXNoble = Object.freeze({\n"
    "  chacha20poly1305: __m['c/chacha'].chacha20poly1305,\n"
    "  randomBytes: __m['c/utils'].randomBytes,\n"
    "  sha256: __m['h/sha2'].sha256,\n"
    "  hmac: __m['h/hmac'].hmac,\n"
    "  hkdf: __m['h/hkdf'].hkdf,\n"
    "});\n})();\n"
)
out.write_text("".join(parts))
print(f"wrote {out} ({out.stat().st_size} bytes), ciphers {versions['ciphers']}, hashes {versions['hashes']}")
