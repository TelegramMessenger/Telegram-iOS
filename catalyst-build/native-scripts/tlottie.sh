#!/bin/sh
# Build tlottie (Rust, submodules/tlottie/tlottie) as a Mac Catalyst static library.
#
# Reproduces //submodules/tlottie:tlottie_archive (rust_static_library in
# submodules/tlottie/BUILD): crate_name tlottie, crate-type staticlib, features
# cpu,std,c-api, edition 2021, -Copt-level=3 -Ccodegen-units=1 -Cpanic=abort,
# debuginfo=2 (Bazel dbg mode) -- with the target triple changed from
# aarch64-apple-ios to aarch64-apple-ios-macabi (platform 6, minos 15.0).
#
# Command shape follows telegram-macos-master/core-xprojects/tlottie/build.sh
# (cargo rustc --lib --release --locked --features c-api --crate-type staticlib
# --config profile.release.lto=false) and uses the same Rust toolchain as
# third-party/mtproto-engine/rust-toolchain.toml so every Rust staticlib linked
# into the Catalyst binary shares one std (avoids duplicate rust_eh_personality).
#
# Usage: sh catalyst-build/native-scripts/tlottie.sh
# Output: catalyst-build/native/submodules/tlottie/libtlottie.a (+ include/tlottie.h copy)
set -eu

ROOT="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
SRC_CRATE="$ROOT/submodules/tlottie/tlottie"
WORK="$ROOT/catalyst-build/native-work/tlottie"
OUT="$ROOT/catalyst-build/native/submodules/tlottie"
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
echo "== tlottie: copying crate sources to $WORK/src"
mkdir -p "$WORK" "$OUT"
rm -rf "$WORK/src"
mkdir -p "$WORK/src"
# Never build inside the repo source tree: copy the crate (without any target/ dir).
rsync -a --exclude 'target/' "$SRC_CRATE/" "$WORK/src/"

RUSTUP_TOOLCHAIN="$TOOLCHAIN" "$CARGO_BIN" fetch --manifest-path "$WORK/src/Cargo.toml" --locked

echo "== tlottie: cargo rustc (toolchain $TOOLCHAIN, target $RUST_TARGET, min iOS $DEPLOYMENT_TARGET)"
# opt-level=3 and codegen-units=1 already come from [profile.release] in Cargo.toml.
# lto=false matches the Mac build script (Bazel does not LTO either).
# panic=abort and debug=2 match the rustc flags of the Bazel iOS build
# (libtlottie.a-0.params: -Cpanic=abort, --codegen=debuginfo=2).
env -u MACOSX_DEPLOYMENT_TARGET \
RUSTUP_TOOLCHAIN="$TOOLCHAIN" \
IPHONEOS_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
CARGO_TARGET_DIR="$WORK/target" \
"$CARGO_BIN" rustc \
    --manifest-path "$WORK/src/Cargo.toml" \
    --lib \
    --release \
    --locked \
    --offline \
    --features c-api \
    --crate-type staticlib \
    --target "$RUST_TARGET" \
    --config 'profile.release.lto=false' \
    --config 'profile.release.panic="abort"' \
    --config 'profile.release.debug=2' \
    --config 'profile.release.opt-level=3' \
    --config 'profile.release.codegen-units=1'

BUILT="$WORK/target/$RUST_TARGET/release/libtlottie.a"
[ -f "$BUILT" ] || { echo "expected $BUILT" >&2; exit 1; }

echo "== tlottie: installing outputs to $OUT"
cp -f "$BUILT" "$OUT/libtlottie.a"
# The C header consumers include as "tlottie.h" (TLottieAnimation.mm, built with
# -I submodules/tlottie/tlottie/include). Bazel ships it from the source tree; a
# copy is placed next to the archive for convenience.
mkdir -p "$OUT/include"
cp -f "$SRC_CRATE/include/tlottie.h" "$OUT/include/tlottie.h"

echo "== tlottie: verifying"
lipo -archs "$OUT/libtlottie.a"
otool -l "$OUT/libtlottie.a" 2>/dev/null | grep -A4 LC_BUILD_VERSION | sort -u
PLATFORMS="$(otool -l "$OUT/libtlottie.a" 2>/dev/null | grep -A4 LC_BUILD_VERSION | grep 'platform' | sort -u | tr -d ' ')"
[ "$PLATFORMS" = "platform6" ] || { echo "unexpected platforms: $PLATFORMS" >&2; exit 1; }
nm -gU "$OUT/libtlottie.a" 2>/dev/null | grep ' T _tlottie_' | awk '{print $3}' | sort -u

END=$(date +%s)
echo "== tlottie: done in $((END-START)) s -> $OUT/libtlottie.a ($(du -h "$OUT/libtlottie.a" | cut -f1))"
