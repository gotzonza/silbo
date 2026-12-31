#!/bin/bash
# Rebuilds vendor/tinyasr/libtinyasr.a (TinyASR for macOS arm64) from its source, pinned to a commit.
# Upstream publishes no binaries, so the result is committed: building Silbo doesn't need Rust.
# Only needed to update TinyASR. Requires Rust (https://rustup.rs).
# Usage: ./scripts/build-tinyasr.sh
set -euo pipefail
cd "$(dirname "$0")/.."

REPO=https://github.com/dkaraush/tinyasr
COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
OUT="$PWD/vendor/tinyasr"

command -v cargo >/dev/null || { echo "Error: Rust not found. See https://rustup.rs" >&2; exit 1; }
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
# Only the sources: the repository also carries every model (over 1 GB).
git clone -q --filter=blob:none --no-checkout "$REPO" "$WORK"
git -C "$WORK" sparse-checkout set --no-cone /src/ /include/ /Cargo.toml /README.md /LICENSE
git -C "$WORK" checkout -q "$COMMIT"

# Same minimum macOS as Silbo; no paths of this machine in the binary.
export MACOSX_DEPLOYMENT_TARGET=14.0
export RUSTFLAGS="--remap-path-prefix=$WORK=tinyasr --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=cargo --remap-path-prefix=$(rustc --print sysroot)=rust"
(cd "$WORK" && cargo build --release --features c-api --target aarch64-apple-darwin)

# The static library carries all of Rust's standard library (23 MB). Link into a single object only the
# members the C API needs, with nothing else visible (so it can't clash with other libraries).
LIB="$WORK/target/aarch64-apple-darwin/release/libtinyasr.a"
grep -oE '\btinyasr_[a-z_]+\(' "$WORK/include/tinyasr.h" | tr -d '(' | sort -u | sed 's/^/_/' > "$WORK/exports"
xcrun ld -r -arch arm64 -platform_version macos 14.0 14.0 -x -S -exported_symbols_list "$WORK/exports" \
    $(sed 's/^/-u /' "$WORK/exports") "$LIB" -o "$WORK/tinyasr.o"
rm -f "$OUT/libtinyasr.a"
ZERO_AR_DATE=1 xcrun libtool -static -D -o "$OUT/libtinyasr.a" "$WORK/tinyasr.o"
cp "$WORK/LICENSE" "$OUT/LICENSE"
cp "$WORK/include/tinyasr.h" Sources/CTinyASR/include/tinyasr.h
echo "OK -> vendor/tinyasr/libtinyasr.a ($(du -h "$OUT/libtinyasr.a" | cut -f1 | tr -d ' '))"
