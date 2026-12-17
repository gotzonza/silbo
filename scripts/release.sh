#!/bin/bash
# Publishes a downloadable version: builds signed with Developer ID, notarizes, creates Silbo-<version>.dmg,
# signs it for Sparkle, writes appcast.xml and uploads both as a GitHub Release. It also updates the
# Homebrew cask (Casks/silbo.rb): commit and push that change afterwards.
# The version comes from CFBundleShortVersionString in Resources/Info.plist; bump CFBundleVersion too
# (Sparkle compares it to decide whether an update is newer).
#
# One-time setup:
#   1. A "Developer ID Application" certificate in the keychain
#      (Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application).
#   2. Notarization credentials stored in the keychain:
#        xcrun notarytool store-credentials silbo --apple-id <your Apple ID> --team-id <Team ID>
#   3. The Sparkle EdDSA private key in the keychain (created once with
#      .build/artifacts/sparkle/Sparkle/bin/generate_keys; its public half is SUPublicEDKey in Info.plist).
#      Back it up with `generate_keys -x <file>`: without it, existing installs can't be updated.
#   With several Developer ID teams, pick one with TEAM_ID=<Team ID>.
#
# Usage: ./scripts/release.sh            (DRY_RUN=1 to upload nothing to GitHub)
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM_ID="${TEAM_ID:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-silbo}"
REPO="${REPO:-gotzonza/silbo}"

step() { printf '\n\033[1;35m==>\033[0m \033[1m%s\033[0m\n' "$1"; }
fail() { printf '\033[1;31mError:\033[0m %s\n' "$1" >&2; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" Resources/Info.plist)
MIN_OS=$(/usr/libexec/PlistBuddy -c "Print LSMinimumSystemVersion" Resources/Info.plist)
SIGN_UPDATE=.build/artifacts/sparkle/Sparkle/bin/sign_update
TAG="v$VERSION"
DMG="build/Silbo-$VERSION.dmg"

# In "Developer ID Application: Name (XXXXXXXXXX)" the part in parentheses is the Team ID.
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

notarize() {   # $1: .zip or .dmg file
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

step "Signing the update for Sparkle"
[[ -x "$SIGN_UPDATE" ]] || fail "Sparkle tools missing: run swift build first."
# Prints: sparkle:edSignature="…" length="…"
ED_ATTRS=$("$SIGN_UPDATE" "$DMG") || fail "No Sparkle signing key in the keychain (see the setup at the top)."
cat > build/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Silbo</title>
    <item>
      <title>Silbo $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_OS</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://github.com/$REPO/releases/tag/$TAG</sparkle:releaseNotesLink>
      <enclosure url="https://github.com/$REPO/releases/download/$TAG/Silbo-$VERSION.dmg" $ED_ATTRS type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML

step "Updating the Homebrew cask"
DMG_SHA=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
sed -i '' -E "s/^  version \".*\"/  version \"$VERSION\"/; s/^  sha256 \".*\"/  sha256 \"$DMG_SHA\"/" Casks/silbo.rb

if [[ "${DRY_RUN:-0}" == 1 ]]; then
    printf '\nDry run: %s is ready, nothing uploaded.\n' "$DMG"
    exit 0
fi

step "Publishing GitHub release $TAG"
gh release create "$TAG" "$DMG" build/appcast.xml --repo "$REPO" --title "Silbo $VERSION" --notes "Download **Silbo-$VERSION.dmg**, open it and drag Silbo to Applications.

Requires an Apple Silicon Mac. Tested on macOS 27; older versions may work but are untested. Signed and notarized by Apple.
On first use, allow Microphone (to record) and Accessibility (to paste) access."
printf '\nDone: https://github.com/%s/releases/tag/%s\n' "$REPO" "$TAG"
printf 'Casks/silbo.rb now points to %s: commit and push it so `brew upgrade` sees the new version.\n' "$VERSION"
