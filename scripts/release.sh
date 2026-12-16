#!/bin/bash
# Publica una versión descargable: compila firmando con Developer ID, notariza, crea Silbo-<versión>.dmg
# y lo sube como GitHub Release. La versión sale de CFBundleShortVersionString en Resources/Info.plist.
#
# Requisitos (una sola vez):
#   1. Certificado "Developer ID Application" en el llavero
#      (Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application).
#   2. Credenciales de notarización guardadas en el llavero:
#        xcrun notarytool store-credentials silbo --apple-id <tu Apple ID> --team-id <Team ID>
#   Con varios equipos con Developer ID, elige uno con TEAM_ID=<Team ID>.
#
# Uso: ./scripts/release.sh            (DRY_RUN=1 para no subir nada a GitHub)
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM_ID="${TEAM_ID:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-silbo}"
REPO="${REPO:-gotzonza/silbo}"

step() { printf '\n\033[1;35m==>\033[0m \033[1m%s\033[0m\n' "$1"; }
fail() { printf '\033[1;31mError:\033[0m %s\n' "$1" >&2; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
TAG="v$VERSION"
DMG="build/Silbo-$VERSION.dmg"

# En "Developer ID Application: Nombre (XXXXXXXXXX)" lo de los paréntesis es el Team ID.
CERT=$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep -F "(${TEAM_ID}" | head -1 || true)
[[ -n "$CERT" ]] || fail "No 'Developer ID Application' certificate${TEAM_ID:+ for team $TEAM_ID} in the keychain."
SIGN_ID=$(awk '{print $2}' <<< "$CERT")
TEAM_ID=$(sed -E 's/.*\(([A-Z0-9]{10})\)".*/\1/' <<< "$CERT")
echo "Signing as: $(sed -E 's/.*"(.*)"/\1/' <<< "$CERT")"
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 \
    || fail "No notarization credentials. Run: xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <Apple ID> --team-id $TEAM_ID"
if [[ "${DRY_RUN:-0}" != 1 ]]; then
    export GH_TOKEN="${GH_TOKEN:-$(gh auth token --user "${REPO%%/*}" 2>/dev/null || gh auth token)}"
    gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1 && fail "Release $TAG already exists: bump CFBundleShortVersionString."
fi

step "Building Silbo $VERSION"
SIGN_ID="$SIGN_ID" RELEASE=1 ./scripts/build-app.sh

notarize() {   # $1: fichero .zip o .dmg
    xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > build/notary.json \
        || true
    if ! grep -q '"status" *: *"Accepted"' build/notary.json; then
        cat build/notary.json >&2
        id=$(sed -n 's/.*"id" *: *"\([^"]*\)".*/\1/p' build/notary.json | head -1)
        [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2
        fail "Notarization of $1 was rejected."
    fi
}

step "Notarizing the app (this takes a few minutes)"
ditto -c -k --keepParent build/Silbo.app build/Silbo.zip
notarize build/Silbo.zip
xcrun stapler staple build/Silbo.app
rm build/Silbo.zip

step "Creating $DMG"
STAGE=$(mktemp -d)
cp -R build/Silbo.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "Silbo" -srcfolder "$STAGE" -fs HFS+ -format UDZO "$DMG"
rm -rf "$STAGE"
codesign --force --sign "$SIGN_ID" --timestamp "$DMG"

step "Notarizing the disk image"
notarize "$DMG"
xcrun stapler staple "$DMG"
spctl -a -t open --context context:primary-signature -v "$DMG"

if [[ "${DRY_RUN:-0}" == 1 ]]; then
    printf '\nDry run: %s is ready, nothing uploaded.\n' "$DMG"
    exit 0
fi

step "Publishing GitHub release $TAG"
gh release create "$TAG" "$DMG" --repo "$REPO" --title "Silbo $VERSION" --notes "Download **Silbo-$VERSION.dmg**, open it and drag Silbo to Applications.

Requires an Apple Silicon Mac. Tested on macOS 27; older versions may work but are untested. Signed and notarized by Apple.
On first use, allow Microphone (to record) and Accessibility (to paste) access."
printf '\nDone: https://github.com/%s/releases/tag/%s\n' "$REPO" "$TAG"
