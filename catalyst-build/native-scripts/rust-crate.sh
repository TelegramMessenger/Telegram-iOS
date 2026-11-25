#!/bin/sh
# Build a dependency-free Rust crate of this checkout as a Mac Catalyst static library, the way its
# rust_static_library builds it for iOS: crate-type staticlib, the crate's features plus c-api,
# -Copt-level=3 -Ccodegen-units=1 -Cpanic=abort, no LTO, debuginfo=2 (Bazel dbg mode), with the
# target triple changed from aarch64-apple-ios to aarch64-apple-ios-macabi (platform 6, minos 15.0).
#
# Same toolchain as tlottie.sh (third-party/mtproto-engine/rust-toolchain.toml), so every Rust archive
# in the Catalyst binary shares one std. No LTO for the same reason: LTO would internalize std into
# the crate's objects and duplicate it (see third-party/tinyasr/BUILD).
#
# Usage: sh catalyst-build/native-scripts/rust-crate.sh <name> <crate dir> <output package dir>
# Output: catalyst-build/native/<output package dir>/lib<name>.a (+ include/<name>.h copy)
set -eu

NAME="$1"
ROOT="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
SRC_CRATE="$ROOT/$2"
WORK="$ROOT/catalyst-build/native-work/$NAME"
OUT="$ROOT/catalyst-build/native/$3"
TOOLCHAIN_FILE="$ROOT/third-party/mtproto-engine/rust-toolchain.toml"

RUST_TARGET="aarch64-apple-ios-macabi"
DEPLOYMENT_TARGET="15.0"
TOOLCHAIN="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "$TOOLCHAIN_FILE")"
[ -n "$TOOLCHAIN" ] || { echo "cannot read channel from $TOOLCHAIN_FILE" >&2; exit 1; }

CARGO_BIN="${CARGO:-$(command -v cargo || echo "$HOME/.cargo/bin/cargo")}"
RUSTUP_BIN="$(dirname "$CARGO_BIN")/rustup"

if ! "$RUSTUP_BIN" target list --installed --toolchain "$TOOLCHAIN" | grep -qx "$RUST_TARGET"; then
    echo "Rust target $RUST_TARGET is not installed for toolchain $TOOLCHAIN; run:" >&2
    echo "  rustup target add --toolchain $TOOLCHAIN $RUST_TARGET" >&2
    exit 1
fi

START=$(date +%s)
echo "== $NAME: copying crate sources to $WORK/src"
mkdir -p "$WORK" "$OUT"
rm -rf "$WORK/src"
mkdir -p "$WORK/src"
# Never build inside the repo source tree: copy the crate (without any target/ dir or model files).
rsync -a --exclude 'target/' --exclude 'models/' --exclude 'web/' --exclude '*.bin' "$SRC_CRATE/" "$WORK/src/"

# The crates have no dependencies; tinyasr ships no Cargo.lock, so --locked only where there is one.
LOCKED=""
[ -f "$WORK/src/Cargo.lock" ] && LOCKED="--locked"

echo "== $NAME: cargo rustc (toolchain $TOOLCHAIN, target $RUST_TARGET, min iOS $DEPLOYMENT_TARGET)"
# Default features are ["std"]; Bazel builds with std + c-api, so only c-api is added here.
env -u MACOSX_DEPLOYMENT_TARGET \
RUSTUP_TOOLCHAIN="$TOOLCHAIN" \
IPHONEOS_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
CARGO_TARGET_DIR="$WORK/target" \
"$CARGO_BIN" rustc \
    --manifest-path "$WORK/src/Cargo.toml" \
    --lib \
    --release \
    $LOCKED \
    --offline \
    --features c-api \
    --crate-type staticlib \
    --target "$RUST_TARGET" \
    --config 'profile.release.lto=false' \
    --config 'profile.release.panic="abort"' \
    --config 'profile.release.debug=2' \
    --config 'profile.release.opt-level=3' \
    --config 'profile.release.codegen-units=1'

BUILT="$WORK/target/$RUST_TARGET/release/lib$NAME.a"
[ -f "$BUILT" ] || { echo "expected $BUILT" >&2; exit 1; }

echo "== $NAME: installing outputs to $OUT"
cp -f "$BUILT" "$OUT/lib$NAME.a"
if [ -f "$SRC_CRATE/include/$NAME.h" ]; then
    mkdir -p "$OUT/include"
    cp -f "$SRC_CRATE/include/$NAME.h" "$OUT/include/$NAME.h"
fi

echo "== $NAME: verifying"
lipo -archs "$OUT/lib$NAME.a"
PLATFORMS="$(otool -l "$OUT/lib$NAME.a" 2>/dev/null | grep -A4 LC_BUILD_VERSION | grep 'platform' | sort -u | tr -d ' ')"
[ "$PLATFORMS" = "platform6" ] || { echo "unexpected platforms: $PLATFORMS" >&2; exit 1; }
nm -gU "$OUT/lib$NAME.a" 2>/dev/null | grep " T _${NAME}_" | awk '{print $3}' | sort -u | head -20

END=$(date +%s)
echo "== $NAME: done in $((END-START)) s -> $OUT/lib$NAME.a ($(du -h "$OUT/lib$NAME.a" | cut -f1))"
