#!/bin/zsh
# Baut die iPhone-App (Release, Team der Rummeyer Consulting GmbH) und installiert sie auf einem
# angeschlossenen iPhone. Aufruf: scripts/ios-install.sh [Geräte-ID]   (ohne: erstes gekoppeltes iPhone)
set -euo pipefail
ROOT="${0:A:h:h}"
cd "$ROOT/iOS"
command -v xcodegen >/dev/null && xcodegen generate --quiet
DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && /available/ && /physical/ {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]+$/) {print $i; exit}}')}"
[ -z "$DEVICE" ] && { echo "Kein gekoppeltes iPhone gefunden." >&2; exit 1; }
xcodebuild -project SmartRadioPlayer-iOS.xcodeproj -scheme SmartRadioPlayer-iOS -configuration Release \
  -destination "id=$DEVICE" -derivedDataPath "$ROOT/build/ios" -allowProvisioningUpdates build -quiet
APP="$ROOT/build/ios/Build/Products/Release-iphoneos/SmartRadioPlayer.app"
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" com.rummeyer.SmartRadioPlayer
