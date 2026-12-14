#!/bin/zsh
# Holt das macOS-Entwicklungsprofil für com.rummeyer.SmartRadioPlayer (Team 2JQQ4S3FLN) nach
# build/SmartRadioPlayer.provisionprofile. Die App wird per SwiftPM gebaut, nicht von Xcode; das
# iCloud-Entitlement (Senderabgleich) verlangt aber ein eingebettetes Profil. Deshalb baut das Skript
# eine leere Hilfs-App mit derselben Bundle-ID und denselben Entitlements und lässt Xcode signieren
# (-allowProvisioningUpdates): Xcode aktiviert dabei iCloud an der App-ID, registriert diesen Mac
# und legt das Profil an. Danach übernimmt das Skript Profil und Signier-Identität.
#
# Aufruf: scripts/mac-profile.sh   (make-app.sh ruft es selbst auf, wenn das Profil fehlt oder abläuft)
set -euo pipefail

TEAM_ID=2JQQ4S3FLN
BUNDLE_ID=com.rummeyer.SmartRadioPlayer
ROOT="${0:A:h:h}"
WORK="$ROOT/build/mac-profile"
rm -rf "$WORK"
mkdir -p "$WORK/Stub"
echo 'print("stub")' > "$WORK/Stub/main.swift"
cat > "$WORK/project.yml" <<YML
name: ProfileStub
targets:
  ProfileStub:
    type: application
    platform: macOS
    deploymentTarget: "14.0"
    sources: [Stub]
    entitlements:
      path: Stub/Stub.entitlements
      properties:
        com.apple.developer.ubiquity-kvstore-identifier: \$(TeamIdentifierPrefix)\$(CFBundleIdentifier)
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $BUNDLE_ID
        PRODUCT_NAME: ProfileStub
        DEVELOPMENT_TEAM: $TEAM_ID
        CODE_SIGN_STYLE: Automatic
        GENERATE_INFOPLIST_FILE: YES
        ENABLE_HARDENED_RUNTIME: YES
YML
cd "$WORK"
xcodegen generate --quiet
xcodebuild -project ProfileStub.xcodeproj -scheme ProfileStub -configuration Debug -derivedDataPath "$WORK/dd" \
  -destination "platform=macOS,arch=$(uname -m)" -allowProvisioningUpdates -allowProvisioningDeviceRegistration build -quiet
STUB="$WORK/dd/Build/Products/Debug/ProfileStub.app"
cp "$STUB/Contents/embedded.provisionprofile" "$ROOT/build/SmartRadioPlayer.provisionprofile"
# Identität, mit der Xcode signiert hat – das Profil gilt nur für dieses Zertifikat.
codesign -dvv "$STUB" 2>&1 | sed -n 's/^Authority=\(Apple Development.*\)/\1/p' | head -1 > "$ROOT/build/SmartRadioPlayer.identity"
echo "Profil: build/SmartRadioPlayer.provisionprofile ($(cat "$ROOT/build/SmartRadioPlayer.identity"))"
rm -rf "$WORK"
