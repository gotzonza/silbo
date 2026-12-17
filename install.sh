#!/bin/bash
# Installs Silbo: downloads the model (if missing), builds the app, copies it to Applications and opens it.
# Usage: ./install.sh
set -euo pipefail
cd "$(dirname "$0")"

MODEL=models/whistle.cact
MODEL_URL="https://huggingface.co/Cactus-Compute/whistle/resolve/88cb00eeb8928ddbcd410b491584f938ba030b07/whistle.cact"
MODEL_SHA256="b6e02f048568ac5d01a2042556c658061e699acbc0aa2a1439f52f3d461dffeb"

step() { printf '\n\033[1;35m==>\033[0m \033[1m%s\033[0m\n' "$1"; }
fail() { printf '\033[1;31mError:\033[0m %s\n' "$1" >&2; exit 1; }

# 1. Requirements
[[ "$(uname -s)" == "Darwin" ]] || fail "Silbo only runs on macOS."
[[ "$(uname -m)" == "arm64" ]] || fail "Silbo needs an Apple Silicon Mac (arm64)."
macos_major=$(sw_vers -productVersion | cut -d. -f1)
(( macos_major >= 14 )) || fail "Silbo needs macOS 14 or later."
command -v swift >/dev/null || fail "Swift not found. Install Xcode or run: xcode-select --install"

# 2. Model
if [[ -f "$MODEL" ]] && [[ "$(shasum -a 256 "$MODEL" | cut -d' ' -f1)" == "$MODEL_SHA256" ]]; then
    step "Model already downloaded"
else
    step "Downloading the Whistle model (17 MB)"
    mkdir -p models
    curl -fL --progress-bar -o "$MODEL.part" "$MODEL_URL"
    [[ "$(shasum -a 256 "$MODEL.part" | cut -d' ' -f1)" == "$MODEL_SHA256" ]] \
        || { rm -f "$MODEL.part"; fail "Downloaded model checksum doesn't match."; }
    mv "$MODEL.part" "$MODEL"
fi

# 3. Build (also downloads the Cactus runtime)
step "Building Silbo"
./scripts/build-app.sh

# 4. Install
DEST=/Applications
[[ -w "$DEST" ]] || DEST="$HOME/Applications"
mkdir -p "$DEST"
step "Installing to $DEST"
pkill -x Silbo 2>/dev/null && sleep 1 || true
rm -rf "$DEST/Silbo.app"
cp -R build/Silbo.app "$DEST/"

# 5. Open
step "Opening Silbo"
open "$DEST/Silbo.app"
printf '\nDone! Look for the Silbo icon in the menu bar.\n'
printf 'On first use, allow Microphone (to record) and Accessibility (to paste) access.\n'
