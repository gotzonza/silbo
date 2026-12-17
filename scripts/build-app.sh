#!/bin/bash
# Builds Silbo and assembles build/Silbo.app. Signs with SIGN_ID (a stable certificate keeps the
# Accessibility permission across rebuilds). Without SIGN_ID it uses the first "Apple Development"
# certificate in the keychain and, if there is none, signs ad hoc (permissions must be granted again).
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/fetch-cactus.sh
swift build -c release --product Silbo
swift build -c release --product silbo-engine
APP=build/Silbo.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp .build/release/Silbo "$APP/Contents/MacOS/Silbo"
cp .build/release/silbo-engine "$APP/Contents/MacOS/silbo-engine"
# ditto keeps the framework's symlinks (Versions/Current), which codesign requires.
ditto .build/release/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp models/whistle.cact "$APP/Contents/Resources/whistle.cact"
strip -x "$APP/Contents/MacOS/Silbo" "$APP/Contents/MacOS/silbo-engine"
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
echo "Signing with: ${SIGN_ID:-ad hoc}"
# RELEASE=1 (used by scripts/release.sh): hardened runtime + secure timestamp, required for notarization.
EXTRA=()
[[ "${RELEASE:-0}" == 1 ]] && EXTRA=(--options runtime --timestamp)
sign() { codesign --force --sign "${SIGN_ID:--}" ${EXTRA[@]+"${EXTRA[@]}"} "$@"; }
# Inside out: Sparkle's helpers, then the framework, then the engine and the app (no --deep).
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
sign "$SPARKLE/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
sign "$SPARKLE/Autoupdate"
sign "$SPARKLE/Updater.app"
sign "$APP/Contents/Frameworks/Sparkle.framework"
sign --identifier dev.silbo.Silbo.engine "$APP/Contents/MacOS/silbo-engine"
sign --entitlements Resources/Silbo.entitlements --identifier dev.silbo.Silbo "$APP"
codesign --verify --strict "$APP"
echo "OK -> $APP ($(du -sh "$APP" | cut -f1))"
