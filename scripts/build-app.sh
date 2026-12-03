#!/bin/bash
# Compila Silbo y monta build/Silbo.app. Firma con SIGN_ID (certificado estable = los permisos
# de Accesibilidad sobreviven a las recompilaciones). Sin SIGN_ID usa el primer certificado
# "Apple Development" del llavero y, si no hay ninguno, firma ad hoc (hay que volver a dar permisos).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Silbo
swift build -c release --product silbo-engine
APP=build/Silbo.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Silbo "$APP/Contents/MacOS/Silbo"
cp .build/release/silbo-engine "$APP/Contents/MacOS/silbo-engine"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp models/whistle.cact "$APP/Contents/Resources/whistle.cact"
strip -x "$APP/Contents/MacOS/Silbo" "$APP/Contents/MacOS/silbo-engine"
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
echo "Firmando con: ${SIGN_ID:-ad hoc}"
# RELEASE=1 (lo usa scripts/release.sh): hardened runtime + sello de tiempo, requisitos para notarizar.
EXTRA=()
[[ "${RELEASE:-0}" == 1 ]] && EXTRA=(--options runtime --timestamp)
codesign --force --sign "${SIGN_ID:--}" ${EXTRA[@]+"${EXTRA[@]}"} --identifier dev.silbo.Silbo.engine "$APP/Contents/MacOS/silbo-engine"
codesign --force --sign "${SIGN_ID:--}" ${EXTRA[@]+"${EXTRA[@]}"} --entitlements Resources/Silbo.entitlements --identifier dev.silbo.Silbo "$APP"
echo "OK -> $APP ($(du -sh "$APP" | cut -f1))"
