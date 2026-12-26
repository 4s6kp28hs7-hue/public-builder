#!/bin/bash
# L'icona con il Liquid Glass (icon/AppIcon.icon) dentro l'app compilata.
# Il pacchetto di Playgrounds accetta solo l'icona PNG: qui si ricompila il catalogo con il file di Icon Composer.
# Uso: tools/app_icon.sh <app> <catalogo Assets.xcassets>. Se qualcosa non torna, l'app resta com'era (icona PNG).
set -euo pipefail
APP="$1"; CAT="$2"; ICON="$(cd "$(dirname "$0")/.." && pwd)/icon/AppIcon.icon"
T=$(mktemp -d); mkdir "$T/out"
names() { xcrun assetutil --info "$1" 2>/dev/null | python3 -c 'import json,sys; print("\n".join(sorted({x["Name"] for x in json.load(sys.stdin) if x.get("Name")})))'; }

CAR=$(find "$APP" -maxdepth 2 -name Assets.car | head -1)
[ -n "$CAR" ] || { echo "error: Assets.car non trovato"; exit 1; }
cp -R "$CAT" "$T/Assets.xcassets"; rm -rf "$T/Assets.xcassets/AppIcon.appiconset"
# il colore d'accento di Package.swift (.presetColor(.red)): lo aggiunge Playgrounds mentre compila, qui va rimesso
mkdir "$T/Assets.xcassets/__PresetAccentColor.colorset"
cat > "$T/Assets.xcassets/__PresetAccentColor.colorset/Contents.json" <<'J'
{ "colors" : [ { "color" : { "platform" : "ios", "reference" : "systemRedColor" }, "idiom" : "universal" } ],
  "info" : { "author" : "xcode", "version" : 1 } }
J
# le icone negli altri colori d'accento (tools/app_icons.py): l'app le mette con setAlternateIconName (HomeIcon.swift)
OTHERS=(); ALT=()
for i in "$(dirname "$ICON")"/AppIcon?*.icon; do
  OTHERS+=("$i"); ALT+=(--alternate-app-icon "$(basename "$i" .icon)")
done
xcrun actool "$T/Assets.xcassets" "$ICON" "${OTHERS[@]}" --compile "$T/out" --app-icon AppIcon "${ALT[@]}" --platform iphoneos \
  --minimum-deployment-target 26.0 --target-device ipad --target-device iphone \
  --output-partial-info-plist "$T/icon.plist" --errors --warnings --output-format human-readable-text

# nessuna immagine dell'app deve mancare nel catalogo nuovo
names "$CAR" > "$T/prima"; names "$T/out/Assets.car" > "$T/dopo"
echo "Immagini prima: $(wc -l < "$T/prima"), dopo: $(wc -l < "$T/dopo")"
# (i pezzi delle icone, AppIcon…/Color-1, cambiano nome da soli)
MISSING=$(comm -23 "$T/prima" "$T/dopo" | grep -v "^AppIcon.*/" || true)
if [ -n "$MISSING" ]; then echo "error: mancano nel catalogo nuovo:"; echo "$MISSING"; exit 1; fi

cp "$T/out/Assets.car" "$CAR"
rm -f "$APP"/AppIcon*.png; cp "$T/out"/AppIcon*.png "$APP/"
PB=/usr/libexec/PlistBuddy
$PB -c "Delete :CFBundleIcons" "$APP/Info.plist" 2>/dev/null || true
$PB -c "Delete :CFBundleIcons~ipad" "$APP/Info.plist" 2>/dev/null || true
$PB -c "Merge $T/icon.plist" "$APP/Info.plist"
$PB -c "Print :CFBundleIcons" "$APP/Info.plist"
for i in "${OTHERS[@]}"; do
  N=$(basename "$i" .icon)
  $PB -c "Print :CFBundleIcons~ipad:CFBundleAlternateIcons:$N" "$APP/Info.plist" >/dev/null || { echo "error: manca l'icona $N"; exit 1; }
done
echo "Icone colorate: ${#OTHERS[@]}"
echo "Icona di Icon Composer nell'app: ok"
