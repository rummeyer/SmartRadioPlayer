#!/bin/sh
# Baut die App, signiert sie mit „Developer ID Application“, lässt sie von Apple notarisieren,
# heftet das Ticket an und packt build/SmartRadioPlayer-<Version>.zip für ein GitHub-Release.
#
# Einmalig nötig:
#   1. Zertifikat „Developer ID Application“ des Teams im Schlüsselbund
#      (Xcode → Einstellungen → Accounts → Team → Zertifikate verwalten → + → Developer ID Application)
#   2. Zugangsdaten für notarytool im Schlüsselbund:
#      xcrun notarytool store-credentials SmartRadioPlayer --apple-id <Apple-ID> --team-id 2JQQ4S3FLN
set -e
cd "$(dirname "$0")/.."

TEAM_ID="${TEAM_ID:-2JQQ4S3FLN}"
PROFILE="${NOTARY_PROFILE:-SmartRadioPlayer}"
APP=build/SmartRadioPlayer.app
VERSION=$(sed -n 's/.*CFBundleShortVersionString<\/key><string>\([^<]*\)<.*/\1/p' scripts/make-app.sh)
ZIP="build/SmartRadioPlayer-$VERSION.zip"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' -v team="($TEAM_ID)" \
    '/Developer ID Application/ && index($2, team) {print $2; exit}')
if [ -z "$IDENTITY" ]; then
    echo "Kein Zertifikat „Developer ID Application“ für Team $TEAM_ID im Schlüsselbund." >&2
    exit 1
fi

./scripts/make-app.sh
# Hardened Runtime und Zeitstempel sind Voraussetzung für die Notarisierung.
codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "Signiert mit: $IDENTITY"

rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"

# Neu packen, damit das angeheftete Ticket im Archiv steckt.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
spctl --assess --type execute --verbose=2 "$APP"
echo "Fertig: $ZIP"
