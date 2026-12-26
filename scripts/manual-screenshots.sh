#!/bin/zsh
# Macht die Bilder von iPhone und iPad für die Anleitung (docs/manual.html): tippt sich dafür im Simulator durch die App
# (iOS/UITests/ManualPictures.swift), mit erfundenen Sendern und ohne Ton. Ergebnis: docs/manual/de und docs/manual/en.
# Legt eigene Simulatoren an und löscht sie danach.
# Aufruf: scripts/manual-screenshots.sh            (alle)
#         scripts/manual-screenshots.sh testPhoneSwipes testPad
set -uo pipefail
ROOT="${0:A:h:h}"
OUT="$ROOT/build/manual"
RUN="$OUT/$(date +%H%M%S)"
mkdir -p "$RUN" "$ROOT/docs/manual/de" "$ROOT/docs/manual/en"
TESTS=($@)
(( $# )) || TESTS=(testPhoneStations testPhoneSwipes testPhoneSongs testPhoneSettings testPad testPadHistory)
for lang in de en; do swift "$ROOT/scripts/demo-art.swift" "$ROOT/build/demo-art/$lang" $lang; done
cd "$ROOT/iOS"
xcodegen generate --quiet
xcodebuild -project SmartRadioPlayer-iOS.xcodeproj -scheme ClickTests -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$ROOT/build/click-tests/derived" build-for-testing > "$RUN/build.log" 2>&1 || { grep 'error:' "$RUN/build.log"; exit 1; }
# Name, Gerät, Breite der Bilder, Tests
run() {
  local name=$1 device=$2 width=$3; shift 3
  (( $# )) || return 0
  local id=$(xcrun simctl create "Anleitung $name" "$device" com.apple.CoreSimulator.SimRuntime.iOS-26-2) || return 1
  xcrun simctl bootstatus "$id" -b > /dev/null
  xcrun simctl status_bar "$id" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
  TEST_RUNNER_DEMO_ART="$ROOT/build/demo-art" xcodebuild -project SmartRadioPlayer-iOS.xcodeproj -scheme ClickTests -destination "id=$id" \
    -derivedDataPath "$ROOT/build/click-tests/derived" -resultBundlePath "$RUN/$name.xcresult" \
    ${@/#/-only-testing:SmartRadioUITests/ManualPictures/} test-without-building > "$RUN/$name.log" 2>&1
  local result=$?
  xcrun simctl shutdown "$id" 2>/dev/null
  xcrun simctl delete "$id"
  grep -E "error: -\[" "$RUN/$name.log" | sed -E 's/.*error: -/  /' | sort -u
  xcrun xcresulttool export attachments --path "$RUN/$name.xcresult" --output-path "$RUN/$name" > /dev/null
  python3 -I - "$RUN/$name" "$ROOT/docs/manual" $width <<'PY'
import json, os, re, subprocess, sys
source, target, width = sys.argv[1:]
for test in json.load(open(f"{source}/manifest.json")):
    for a in test["attachments"]:
        found = re.match(r"(de|en)--(.+?)--", a["suggestedHumanReadableName"])
        if not found: continue
        out = f"{target}/{found[1]}/{found[2]}.png"
        # Bilder der Website: docs/ (Englisch) und docs/de/
        if found[2].startswith("screenshot-"):
            out = f"{target}/../{'de/' if found[1] == 'de' else ''}{found[2]}.png"
        subprocess.run(["sips", "-s", "format", "png", "--resampleWidth", width, f"{source}/{a['exportedFileName']}", "--out", out],
                       check=True, stdout=subprocess.DEVNULL)
PY
  return $result
}
run iPhone "iPhone 17" 552 ${(M)TESTS:#testPhone*} & A=$!
run iPad "iPad Pro 11-inch (M5)" 1600 ${(M)TESTS:#testPad*} & B=$!
FAILED=0
for job in $A $B; do wait $job || FAILED=1; done
echo "Protokolle: $RUN"
exit $FAILED
