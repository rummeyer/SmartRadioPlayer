#!/bin/zsh
# Macht die App-Store-Screenshots (Deutsch und Englisch, 1206 × 2622) im iPhone-Simulator:
# echte App im Debug-Build mit erfundenen Sendern, Songs und Covern (siehe RadioController.loadDemo).
# Ergebnis: appstore/screenshots/<Sprache>/ bzw. <Sprache>/ipad/
# Danach swift scripts/store-titles.swift: setzt die Überschriften für den App Store darüber.
# Aufruf: scripts/store-screenshots.sh                                  (iPhone)
#         scripts/store-screenshots.sh "iPad Pro 13-inch (M5)" /ipad     (iPad, 2064 × 2752)
# Als drittes ein einzelnes Bild, z. B. 2-stations.
set -euo pipefail
ROOT="${0:A:h:h}"
DEVICE="${1:-iPhone 17}"
SUB="${2:-}"
ONLY="${3:-}"
BUNDLE_ID=com.rummeyer.SmartRadioPlayer
ART="$ROOT/build/demo-art"
cd "$ROOT/iOS"
xcodegen generate --quiet
for lang in de en; do swift "$ROOT/scripts/demo-art.swift" "$ART/$lang" $lang; done
xcrun simctl bootstatus "$DEVICE" -b >/dev/null
xcodebuild -project SmartRadioPlayer-iOS.xcodeproj -scheme SmartRadioPlayer-iOS -configuration Debug \
  -destination "platform=iOS Simulator,name=$DEVICE" -derivedDataPath "$ROOT/build/ios-sim" build -quiet
xcrun simctl install "$DEVICE" "$ROOT/build/ios-sim/Build/Products/Debug-iphonesimulator/SmartRadioPlayer.app"
xcrun simctl status_bar "$DEVICE" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
shoot() {
  local lang=$1 name=$2; shift 2
  [[ -z $ONLY || $ONLY = $name ]] || return 0
  mkdir -p "$ROOT/appstore/screenshots/$lang$SUB"
  xcrun simctl launch --terminate-running-process "$DEVICE" $BUNDLE_ID -AppleLanguages "($lang)" -AppleLocale "${lang}_$([ $lang = de ] && echo DE || echo US)" \
    -demoArtwork "$ART/$lang" -demoLikes "<true/>" "$@" >/dev/null
  sleep 6
  xcrun simctl io "$DEVICE" screenshot --mask=ignored "$ROOT/build/shot.png" 2>/dev/null
  # Apple nimmt keine Bilder mit Alphakanal: über JPEG ohne Verlust an sichtbarer Qualität.
  sips -s format jpeg -s formatOptions 100 "$ROOT/build/shot.png" --out "$ROOT/appstore/screenshots/$lang$SUB/$name.jpg" >/dev/null
}
for lang in de en; do
  shoot $lang 1-player -screenshotPlayer 1 -demoAlbum "$([ $lang = de ] && echo Papier und Wind || echo Paper and Wind)"
  shoot $lang 2-stations -screenshotTab stations -stationSort lastPlayed -libraryLayout grid      # laufender Sender oben
  shoot $lang 3-history -screenshotTab history
  shoot $lang 4-no-music -screenshotTab noMusic
done
xcrun simctl status_bar "$DEVICE" clear
xcrun simctl shutdown "$DEVICE"
