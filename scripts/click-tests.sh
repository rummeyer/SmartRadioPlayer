#!/bin/zsh
# Klicktests für iPhone und iPad: tippt sich im Simulator durch die App (iOS/UITests), mit erfundenen Sendern und ohne Ton.
# Legt eigene Simulatoren an und löscht sie danach; vorhandene bleiben unberührt.
# Aufruf: scripts/click-tests.sh            (alle)
#         scripts/click-tests.sh PhoneTests/testHistory PadTests (nur diese Tests oder Klassen, in einem Durchgang)
# Startet nur die Geräte, die gebraucht werden: PhoneTests laufen nicht auf dem iPad, PadTests nur dort.
set -uo pipefail
ROOT="${0:A:h:h}"
OUT="$ROOT/build/click-tests"
RUN="$OUT/$(date +%H%M%S)"
mkdir -p "$RUN"
cd "$ROOT/iOS"
xcodegen generate --quiet
xcodebuild -project SmartRadioPlayer-iOS.xcodeproj -scheme ClickTests -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$OUT/derived" build-for-testing > "$RUN/build.log" 2>&1 || { grep 'error:' "$RUN/build.log"; exit 1; }
TESTS=($@)
(( $# )) || TESTS=(UITests/*Tests.swift(:t:r))
# Name, Gerät, iOS: iOS 18 hat den Mini-Player noch als eigene Leiste.
run() {
  local name=$1 device=$2 os=$3 other=$4      # other: Klasse, die es nur auf dem anderen Gerät gibt
  local only=(${${TESTS:#$other(|/*)}/#/-only-testing:SmartRadioUITests/})
  (( $#only )) || return 0
  local id=$(xcrun simctl create "Klicktest $name" "$device" "com.apple.CoreSimulator.SimRuntime.iOS-$os") || return 1
  xcodebuild -project SmartRadioPlayer-iOS.xcodeproj -scheme ClickTests -destination "id=$id" -derivedDataPath "$OUT/derived" \
    -resultBundlePath "$RUN/$name.xcresult" $only test-without-building > "$RUN/$name.log" 2>&1
  local result=$?
  xcrun simctl shutdown "$id" 2>/dev/null
  xcrun simctl delete "$id"
  echo "== $name: $(grep -c "' passed (" "$RUN/$name.log") bestanden, $(grep -c "' failed (" "$RUN/$name.log") gescheitert, $(grep -c "' skipped (" "$RUN/$name.log") ausgelassen"
  grep -E "error: -\[" "$RUN/$name.log" | sed -E 's/.*error: -/  /' | sort -u
  return $result
}
run iPhone "iPhone 17" 26-2 PadTests & A=$!
run iPad "iPad Pro 13-inch (M5)" 26-2 PhoneTests & B=$!
run iPhone-iOS18 "iPhone 16" 18-4 PadTests & C=$!
FAILED=0
for job in $A $B $C; do wait $job || FAILED=1; done
echo "Protokolle: $RUN"
exit $FAILED
