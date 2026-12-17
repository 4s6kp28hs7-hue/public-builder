#!/usr/bin/env python3
"""Codicons in Idle Pro: checks that every icon of `enum CI` (Codicons.swift) is in the embedded font,
and rebuilds the embedded subset when one is missing.

    python3 tools/codicons_subset.py idle-pro.swiftpm            # check only (exit 1 if icons are missing)
    python3 tools/codicons_subset.py idle-pro.swiftpm --rebuild  # rebuild from the official font

--rebuild downloads @vscode/codicons with `npm pack` (needs npm and fonttools:
pip install --break-system-packages fonttools).
"""
import base64
import glob
import io
import os
import re
import subprocess
import sys
import tarfile
import tempfile

from fontTools import subset
from fontTools.ttLib import TTFont

PACKAGE = "@vscode/codicons@0.0.46-24"


def read(app):
    path = os.path.join(app, "Codicons.swift")
    src = open(path, encoding="utf-8").read()
    head, rest = src.split('private static let base64 = """', 1)
    b64, tail = rest.split('"""', 1)
    codes = [int(c, 16) for c in re.findall(r"case \w+ = 0x([0-9A-Fa-f]+)", src)]
    return path, head, b64, tail, codes


def missing(b64, codes):
    font = TTFont(io.BytesIO(base64.b64decode("".join(b64.split()))))
    cmap = font.getBestCmap()
    return [c for c in codes if c not in cmap]


def official_font():
    tmp = tempfile.mkdtemp()
    subprocess.run(["npm", "pack", PACKAGE, "--silent"], cwd=tmp, check=True, capture_output=True)
    tgz = glob.glob(os.path.join(tmp, "*.tgz"))[0]
    with tarfile.open(tgz) as t:
        return t.extractfile("package/dist/codicon.ttf").read()


def rebuild(app):
    path, head, _, tail, codes = read(app)
    font = TTFont(io.BytesIO(official_font()))
    opts = subset.Options()
    opts.layout_features = []
    opts.name_IDs = ["*"]
    opts.notdef_outline = True
    s = subset.Subsetter(opts)
    s.populate(unicodes=codes)
    s.subset(font)
    # The official font keeps 0 as the left side bearing of every glyph, while the outlines are centered
    # in the 300-unit square. When saving, fontTools recomputes the glyph boxes (xMin = 112 for chevron-right…)
    # and CoreText then draws each icon moved left by its xMin (icons off-center in their buttons since
    # build-47). The bearing is set to the real xMin, so every icon stays where it is drawn in the font.
    glyf, hmtx = font["glyf"], font["hmtx"]
    for name in font.getGlyphOrder():
        g = glyf[name]
        if g.numberOfContours == 0:
            continue
        g.recalcBounds(glyf)
        adv, _ = hmtx[name]
        hmtx[name] = (adv, g.xMin)
    out = io.BytesIO()
    font.save(out)
    b64 = base64.b64encode(out.getvalue()).decode()
    body = "\n" + "\n".join(b64[i:i + 120] for i in range(0, len(b64), 120)) + "\n"
    open(path, "w", encoding="utf-8").write(head + 'private static let base64 = """' + body + '"""' + tail)
    return len(out.getvalue())


def main():
    app = sys.argv[1] if len(sys.argv) > 1 else "idle-pro.swiftpm"
    if "--rebuild" in sys.argv:
        size = rebuild(app)
        print(f"Rebuilt the Codicons subset ({size} bytes)")
    _, _, b64, _, codes = read(app)
    miss = missing(b64, codes)
    if miss:
        print("Icons missing from the embedded font (they show as ?): " + ", ".join(hex(c) for c in miss))
        print("Run: python3 tools/codicons_subset.py " + app + " --rebuild")
        sys.exit(1)
    print(f"All {len(codes)} icons are in the embedded font ✓")


if __name__ == "__main__":
    main()
