#!/bin/zsh
# Macht die Bilder für README und Website (docs/screenshot-*.png): Mac-App im Debug-Build mit erfundenen
# Sendern, Songs und Covern (siehe RadioController.loadDemo), dazu die iPhone-Bilder aus appstore/screenshots/en.
# Eigene Bundle-ID und eigener Benutzerordner: Die echte Senderliste bleibt unberührt, auch bei laufender App.
# Das Terminal braucht die Erlaubnis zur Bildschirmaufnahme. Vorher scripts/store-screenshots.sh laufen lassen.
set -euo pipefail
ROOT="${0:A:h:h}"
OUT="$ROOT/build/mac-screenshots"
APP="$OUT/Demo.app"
ART="$ROOT/build/demo-art"
cd "$ROOT"
if ioreg -n Root -d1 -a | grep -A1 CGSSessionScreenIsLocked | grep -q true; then
  echo "Der Bildschirm ist gesperrt: so entstehen keine brauchbaren Bilder." >&2
  exit 1
fi
swift build
swift scripts/demo-art.swift "$ART"
rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT/home"
cp .build/debug/SmartRadioPlayer "$APP/Contents/MacOS/"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
PLIST="$APP/Contents/Info.plist"
sed -n '/^<?xml/,/^<\/plist>/p' scripts/make-app.sh > "$PLIST"
plutil -replace CFBundleIdentifier -string com.rummeyer.SmartRadioPlayer.demo "$PLIST"
codesign --force --sign - "$APP"

cat > "$OUT/window.swift" <<'SWIFT'
// Nummer des größten sichtbaren normalen Fensters eines Prozesses.
import CoreGraphics
let pid = Int(CommandLine.arguments[1])
let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
func area(_ w: [String: Any]) -> Double { let b = w["kCGWindowBounds"] as! [String: Double]; return b["Width"]! * b["Height"]! }
let mine = all.filter { $0["kCGWindowOwnerPID"] as? Int == pid && $0["kCGWindowLayer"] as? Int == 0 }
if let w = mine.max(by: { area($0) < area($1) }) { print(w["kCGWindowNumber"]!) }
SWIFT
swiftc "$OUT/window.swift" -o "$OUT/window"

shoot() {
  local name=$1; shift
  CFFIXED_USER_HOME="$OUT/home" "$APP/Contents/MacOS/SmartRadioPlayer" -AppleLanguages "(en)" -AppleLocale en_US -volume 1 \
    -appearance light -language en -demoArtwork "$ART" "$@" >/dev/null 2>&1 &
  local pid=$!
  sleep 5
  screencapture -x -o -l"$("$OUT/window" $pid)" "docs/screenshot-$name.png" || { kill $pid; return 1; }
  kill $pid
  wait $pid 2>/dev/null || true
}
shoot home -screenshotSize 920x520
shoot add-station -screenshotSize 920x520 -screenshotTab add
shoot history -screenshotSize 920x520 -screenshotTab history
shoot no-music -screenshotSize 920x520 -screenshotTab noMusic
shoot compact -screenshotSize 540x234
shoot mini-player -screenshotWindow mini
shoot settings -screenshotWindow settings

for pair in stations:2-stations player:1-player history:3-history no-music:4-no-music; do
  sips -s format png -z 1200 552 "appstore/screenshots/en/${pair#*:}.jpg" --out "docs/screenshot-iphone-${pair%%:*}.png" >/dev/null
done
