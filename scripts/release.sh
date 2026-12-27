#!/bin/zsh
# Baut die App, lässt Xcode sie mit „Developer ID“ signieren, notarisiert, heftet das Ticket an
# und packt build/release/SmartRadioPlayer-<Version>.zip für ein GitHub-Release.
#
# Signieren: wie bei macOS-RO über Xcodes Account für Team 2JQQ4S3FLN (Rummeyer Consulting GmbH)
# mit -allowProvisioningUpdates – Xcode nutzt ein von Apple verwaltetes Developer-ID-Zertifikat,
# ein lokales Zertifikat ist nicht nötig. Da das Projekt ein Swift-Package ist, baut das Skript
# das .xcarchive selbst und lässt Xcode nur exportieren.
#
# Notarisieren braucht einmalig ein notarytool-Profil im Schlüsselbund (im Terminal):
#   xcrun notarytool store-credentials SmartRadioPlayer --apple-id <id> --team-id 2JQQ4S3FLN
#
# Aufruf: scripts/release.sh [notary-profile]   (Standard: SmartRadioPlayer)
set -euo pipefail

TEAM_ID=2JQQ4S3FLN
PROFILE="${1:-SmartRadioPlayer}"
ROOT="${0:A:h:h}"
OUT="$ROOT/build/release"
ARCHIVE="$OUT/SmartRadioPlayer.xcarchive"
cd "$ROOT"

echo "== Tests"
swift test

echo "== Build"
./scripts/make-app.sh
APP_SRC="$ROOT/build/SmartRadioPlayer.app"
# Hardened Runtime schon beim Archiv setzen; der Export übernimmt die Signatur-Optionen.
# Die Entitlements (iCloud-Abgleich der Sender) müssen dabei erhalten bleiben: Xcode legt beim Export
# passend dazu ein Developer-ID-Profil an.
codesign --force --options runtime --timestamp=none --entitlements Resources/SmartRadioPlayer.entitlements \
  --sign "$(codesign -dvv "$APP_SRC" 2>&1 | sed -n 's/^Authority=\(Apple Development.*\)/\1/p' | head -1)" "$APP_SRC"

echo "== Archive"
rm -rf "$OUT"
mkdir -p "$ARCHIVE/Products/Applications"
ditto "$APP_SRC" "$ARCHIVE/Products/Applications/SmartRadioPlayer.app"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP_SRC/Contents/Info.plist"; }
cat > "$ARCHIVE/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>ApplicationProperties</key>
  <dict>
    <key>ApplicationPath</key><string>Applications/SmartRadioPlayer.app</string>
    <key>Architectures</key><array><string>arm64</string></array>
    <key>CFBundleIdentifier</key><string>$(plist CFBundleIdentifier)</string>
    <key>CFBundleShortVersionString</key><string>$(plist CFBundleShortVersionString)</string>
    <key>CFBundleVersion</key><string>$(plist CFBundleVersion)</string>
    <key>Team</key><string>$TEAM_ID</string>
  </dict>
  <key>ArchiveVersion</key><integer>2</integer>
  <key>CreationDate</key><date>$(date -u +%Y-%m-%dT%H:%M:%SZ)</date>
  <key>Name</key><string>SmartRadioPlayer</string>
  <key>SchemeName</key><string>SmartRadioPlayer</string>
</dict>
</plist>
PLIST

echo "== Export"
cat > "$OUT/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/export.plist" -exportPath "$OUT" \
  -allowProvisioningUpdates

APP="$OUT/SmartRadioPlayer.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
ZIP="$OUT/SmartRadioPlayer-$VERSION.zip"
codesign -dvv "$APP" 2>&1 | grep -E '^Authority=Developer ID|^Runtime|^TeamIdentifier'
codesign -d --entitlements - "$APP" 2>/dev/null | grep -q ubiquity-kvstore-identifier \
  || { echo "Fehler: iCloud-Entitlement fehlt in der exportierten App." >&2; exit 1; }

echo "== Notarize"
ditto -c -k --keepParent "$APP" "$OUT/notarize.zip"
xcrun notarytool submit "$OUT/notarize.zip" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"
# Ohne Dateiattribute: Als ._-Dateien im Zip machten sie nach `unzip` die Signatur ungültig.
ditto -c -k --norsrc --noextattr --noqtn --keepParent "$APP" "$ZIP"
rm "$OUT/notarize.zip"
echo "== Done: $ZIP"
