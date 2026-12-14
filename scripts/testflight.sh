#!/bin/zsh
# Archiviert die iPhone-App (Team 2JQQ4S3FLN, Rummeyer Consulting GmbH) und lädt sie zu
# App Store Connect hoch; nach der Verarbeitung durch Apple erscheint der Build in TestFlight.
# Signiert und hochgeladen wird über Xcodes Account mit -allowProvisioningUpdates.
# CFBundleVersion (iOS/project.yml) muss für jeden Upload höher sein als beim letzten.
#
# Aufruf: scripts/testflight.sh
set -euo pipefail

TEAM_ID=2JQQ4S3FLN
ROOT="${0:A:h:h}"
OUT="$ROOT/build/testflight"
ARCHIVE="$OUT/SmartRadioPlayer-iOS.xcarchive"
cd "$ROOT/iOS"
command -v xcodegen >/dev/null && xcodegen generate --quiet

rm -rf "$OUT"
mkdir -p "$OUT"

echo "== Archive"
xcodebuild -project SmartRadioPlayer-iOS.xcodeproj -scheme SmartRadioPlayer-iOS -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -derivedDataPath "$ROOT/build/ios" \
  -allowProvisioningUpdates archive -quiet

echo "== Upload"
cat > "$OUT/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/export.plist" -exportPath "$OUT" \
  -allowProvisioningUpdates

echo "== Done: hochgeladen, erscheint nach Apples Verarbeitung in TestFlight"
