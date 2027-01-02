#!/bin/bash
# Baut build/SmartRadioPlayer.app inkl. App-Icon.
# Signiert mit der "Apple Development"-Identität des Teams TEAM_ID (für Shazam nötig), sonst ad hoc.
# Mit Profil (scripts/mac-profile.sh, wird bei Bedarf automatisch geholt) zusätzlich mit iCloud-Entitlement.
# Andere Identität: SIGN_IDENTITY="Apple Development: …" scripts/make-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP="build/SmartRadioPlayer.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/SmartRadioPlayer "$APP/Contents/MacOS/SmartRadioPlayer"

# App-Icon aus Resources/AppIcon.png: Asset-Katalog (Assets.car + AppIcon.icns) wie in Xcode,
# damit Dock, Finder und Dock-Ersatz-Apps (z. B. Magic Dock) das Icon zuverlässig finden.
if [ -f Resources/AppIcon.png ]; then
    XCASSETS="build/Assets.xcassets"
    SET="$XCASSETS/AppIcon.appiconset"
    rm -rf "$XCASSETS"
    mkdir -p "$SET"
    printf '{"info":{"author":"xcode","version":1}}' > "$XCASSETS/Contents.json"
    IMAGES=""
    for size in 16 32 128 256 512; do
        sips -z $size $size Resources/AppIcon.png --out "$SET/icon_${size}.png" >/dev/null
        sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "$SET/icon_${size}@2x.png" >/dev/null
        IMAGES="$IMAGES{\"idiom\":\"mac\",\"size\":\"${size}x${size}\",\"scale\":\"1x\",\"filename\":\"icon_${size}.png\"},"
        IMAGES="$IMAGES{\"idiom\":\"mac\",\"size\":\"${size}x${size}\",\"scale\":\"2x\",\"filename\":\"icon_${size}@2x.png\"},"
    done
    printf '{"images":[%s],"info":{"author":"xcode","version":1}}' "${IMAGES%,}" > "$SET/Contents.json"
    # Absolute Pfade: actool arbeitet über einen Hintergrunddienst, der relative Pfade gegen sein
    # eigenes Startverzeichnis auflöst (z. B. iOS/ nach einem iPhone-Build).
    xcrun actool "$PWD/$XCASSETS" --compile "$PWD/$APP/Contents/Resources" --platform macosx \
        --minimum-deployment-target 14.0 --app-icon AppIcon \
        --output-partial-info-plist "$PWD/build/assets-info.plist" >/dev/null
    rm -rf "$XCASSETS"
fi

# Sprachen (Deutsch = Entwicklungssprache, Englisch übersetzt)
for lproj in Resources/*.lproj; do
    [ -d "$lproj" ] && cp -R "$lproj" "$APP/Contents/Resources/"
done

cp Resources/BufferLoop.m4a Resources/AboutRadio.jpg "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>de</string>
    <key>CFBundleLocalizations</key><array><string>de</string><string>en</string></array>
    <key>CFBundleIdentifier</key><string>com.rummeyer.SmartRadioPlayer</string>
    <key>CFBundleName</key><string>Smart Radio Player</string>
    <key>CFBundleDisplayName</key><string>Smart Radio Player</string>
    <key>CFBundleExecutable</key><string>SmartRadioPlayer</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.3.1.149</string>
    <key>CFBundleVersion</key><string>149</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppleMusicUsageDescription</key><string>Fügt gehörte Songs einer Playlist in deiner Mediathek hinzu, wenn du es möchtest.</string>
    <key>NSAppTransportSecurity</key>
    <!-- Viele Sender gibt es nur über http. -->
    <dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict>
</plist>
PLIST

# Team, in dem die App-ID mit ShazamKit registriert ist (Rummeyer Consulting GmbH).
TEAM_ID="${TEAM_ID:-2JQQ4S3FLN}"
team_identity() {
    security find-identity -v -p codesigning | awk -F'"' '/Apple Development/{print $2}' | while read -r id; do
        ou=$(security find-certificate -c "$id" -p | openssl x509 -noout -subject 2>/dev/null | sed -n 's/.*OU *= *\([A-Z0-9]*\).*/\1/p')
        [ "$ou" = "$TEAM_ID" ] && { echo "$id"; break; }
    done
}

# iCloud-Abgleich der Sender braucht ein eingebettetes Profil; scripts/mac-profile.sh holt es über Xcode.
PROFILE="build/SmartRadioPlayer.provisionprofile"
profile_valid() {
    [ -f "$PROFILE" ] || return 1
    local expires
    expires=$(security cms -D -i "$PROFILE" 2>/dev/null | plutil -extract ExpirationDate raw -o - - 2>/dev/null) || return 1
    [[ "$(date -u +%Y-%m-%dT%H:%M:%SZ)" < "$expires" ]]
}
if [ -z "${SIGN_IDENTITY:-}" ] && ! profile_valid; then
    scripts/mac-profile.sh || echo "Warnung: kein Profil – ohne iCloud-Abgleich der Sender." >&2
fi
if [ -z "${SIGN_IDENTITY:-}" ] && profile_valid && [ -s build/SmartRadioPlayer.identity ]; then
    IDENTITY=$(cat build/SmartRadioPlayer.identity)
    cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
    codesign --force --sign "$IDENTITY" --entitlements Resources/SmartRadioPlayer.entitlements "$APP"
    echo "Signiert mit: $IDENTITY (mit iCloud)"
else
    IDENTITY="${SIGN_IDENTITY:-$(team_identity)}"
    [ -z "$IDENTITY" ] && echo "Warnung: keine Identität für Team $TEAM_ID gefunden – Shazam wird nicht funktionieren." >&2
    codesign --force --sign "${IDENTITY:--}" "$APP"
    echo "Signiert mit: ${IDENTITY:-ad hoc} (ohne iCloud)"
fi
# Bundle bei LaunchServices neu registrieren, damit kein altes (icon-loses) Bundle im Cache bleibt.
touch "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
echo "Fertig: $APP"
