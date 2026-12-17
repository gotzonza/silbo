#!/bin/bash
# Downloads the prebuilt Cactus runtime (libcactus.a for macOS arm64) into vendor/cactus, pinned to a
# Hugging Face revision and checked against its SHA-256. Does nothing if the right file is already there.
# Usage: ./scripts/fetch-cactus.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=4.2.2
REVISION=d5ad8824d2f5305114f9b2eceb1e7c682b4edfc1
SHA256=752bbc33ebe4ddf0028d0aaec20f006800c79f90e96248aa888017823f4870d5
URL="https://huggingface.co/Cactus-Compute/cactus/resolve/$REVISION/releases/$VERSION/macos-arm64/libcactus.a"
LIB=vendor/cactus/libcactus.a

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

if [[ -f "$LIB" ]] && [[ "$(sha "$LIB")" == "$SHA256" ]]; then
    exit 0
fi
echo "Downloading the Cactus runtime $VERSION (2.3 MB)"
curl -fL --progress-bar -o "$LIB.part" "$URL"
if [[ "$(sha "$LIB.part")" != "$SHA256" ]]; then
    rm -f "$LIB.part"
    echo "Error: libcactus.a checksum doesn't match." >&2
    exit 1
fi
mv "$LIB.part" "$LIB"
