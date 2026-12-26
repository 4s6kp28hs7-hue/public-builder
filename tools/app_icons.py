#!/usr/bin/env python3
"""Le icone della Home negli altri colori d'accento: icon/AppIcon<Nome>.icon, da icon/AppIcon.icon (Indigo).
I colori sono quelli di AccentPreset in Theme.swift; i nomi sono gli stessi di HomeIcon.swift.
Uso: python3 tools/app_icons.py [--check]"""
import json, pathlib, re, shutil, sys
ROOT = pathlib.Path(__file__).resolve().parent.parent
BASE = ROOT / "icon/AppIcon.icon"
DEFAULT = "Indigo"
src = (ROOT / "idle-pro.swiftpm/Theme.swift").read_text()
presets = [(n, int(h, 16)) for n, h in re.findall(r'AccentPreset\(name: "([^"]+)", hex: 0x([0-9A-Fa-f]{6})\)', src)]

def rgb(h): return [(h >> 16) & 255, (h >> 8) & 255, h & 255]
def srgb(c): return "srgb:" + ",".join("%.5f" % (min(255, max(0, v)) / 255) for v in c) + ",1.00000"
def light(c, t): return [v + (255 - v) * t for v in c]

def icon(hexa):
    d = json.loads((BASE / "icon.json").read_text())
    c = rgb(hexa)
    # come Indigo: sfumatura leggera chiaro-scuro; nell'aspetto scuro i tratti prendono il colore
    d["fill-specializations"][0]["value"]["linear-gradient"] = [srgb(light(c, .12)), srgb([c[0] - 15, c[1] - 15, c[2] - 9])]
    for g in d["groups"]:
        for l in g["layers"]:
            for f in l["fill-specializations"]:
                if f.get("appearance") == "dark": f["value"]["solid"] = srgb(light(c, .305))
    return json.dumps(d, indent=2) + "\n"

bad = []
for name, h in presets:
    out = ROOT / "icon" / ("AppIcon" + name.replace(" ", "") + ".icon")
    # Indigo: la copia esatta dell'icona dell'app, serve per tornare al colore classico (HomeIcon.swift)
    text = (BASE / "icon.json").read_text() if name == DEFAULT else icon(h)
    if "--check" in sys.argv:
        if not (out / "icon.json").exists() or (out / "icon.json").read_text() != text: bad.append(out.name)
        continue
    (out / "Assets").mkdir(parents=True, exist_ok=True)
    for f in (BASE / "Assets").iterdir(): shutil.copy(f, out / "Assets" / f.name)
    (out / "icon.json").write_text(text)
print("Da rifare: " + ", ".join(bad) if bad else f"{len(presets)} icone colorate ✓")
sys.exit(1 if bad else 0)
