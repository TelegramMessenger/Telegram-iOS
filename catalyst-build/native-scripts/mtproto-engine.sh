#!/bin/bash
# Build third-party/mtproto-engine (Rust MTProto engine, crate mtproto-ffi -> libmtproto_engine_ffi.a)
# for Mac Catalyst (arm64-apple-ios15.0-macabi) with cargo, reproducing the settings of
# //third-party/mtproto-engine:mtproto_engine_ffi_archive + the MODULE.bazel crate annotations:
#   * -Copt-level=3 -Ccodegen-units=1 -Cpanic=abort on every crate  (Cargo [profile.release])
#   * --cfg aes_armv8 on the `aes` crate  (RUSTFLAGS; .cargo/config.toml only covers darwin/ios/ios-sim)
#   * sha2 feature `asm`  (mtproto-core's cfg(target_arch = "aarch64") dependency -> automatic for macabi)
#   * NO LTO  (Cargo.toml says lto = "thin"; overridden to false like the Bazel build, so the app links one std)
# Sources are copied out of the repo and built in a scratch dir; nothing in the repo is touched.
# Outputs mirror the bazel-bin layout of the iOS build under catalyst-build/native/third-party/mtproto-engine/.
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
SRC="$REPO/third-party/mtproto-engine"
WORK="$REPO/catalyst-build/native-work/mtproto-engine"
OUT="$REPO/catalyst-build/native/third-party/mtproto-engine"
TRIPLE=aarch64-apple-ios-macabi

mkdir -p "$WORK" "$OUT"
echo "=== $(date) mtproto-engine macabi build start"
START=$(date +%s)

# 1. Copy the cargo workspace out of the repo (sources only, no target/ dirs).
rm -rf "$WORK/src"
mkdir -p "$WORK/src"
rsync -a --exclude target --exclude 'bazel-*' \
    "$SRC/Cargo.toml" "$SRC/Cargo.lock" "$SRC/rust-toolchain.toml" "$SRC/.cargo" "$SRC/crates" "$SRC/fuzz" \
    "$WORK/src/"
cd "$WORK/src"
rustc --version; cargo --version
rustup target list --installed | grep -qx "$TRIPLE" || { echo "rust-std for $TRIPLE missing: rustup target add $TRIPLE"; exit 1; }

# 2. Fetch crates (the only step that may use the network).
cargo fetch --locked

# 3. Build. --target set => RUSTFLAGS apply to target crates only, not to build scripts / proc-macros.
export IPHONEOS_DEPLOYMENT_TARGET=15.0      # macabi min OS is expressed as the iOS version -> LC_BUILD_VERSION minos 15.0
export CARGO_TARGET_DIR="$WORK/target"
# v0 symbol mangling: the Bazel build (rules_rust toolchain 1.98.1, v0 by default) emits __R symbols;
# cargo's pinned 1.96.1 still defaults to legacy __ZN. v0 only changes Rust-internal symbol names
# (the C ABI is untouched) and is what scripts/verify-ios-link.sh's regexes expect.
export RUSTFLAGS='--cfg aes_armv8 -Csymbol-mangling-version=v0'
unset MACOSX_DEPLOYMENT_TARGET
cargo build --package mtproto-ffi --release --locked --offline \
    --target "$TRIPLE" \
    --config 'profile.release.lto=false'

LIB="$CARGO_TARGET_DIR/$TRIPLE/release/libmtproto_engine_ffi.a"
ls -la "$LIB"

# 4. Lay out like bazel-bin/third-party/mtproto-engine (iOS build), plus a self-contained header copy.
cp -f "$LIB" "$OUT/libmtproto_engine_ffi.a"
mkdir -p "$OUT/MTProtoEngineFFI_modulemap/_" "$OUT/include"
# Bazel's modulemap points at the header in the source tree by a relative path; from
# catalyst-build/native/third-party/mtproto-engine/MTProtoEngineFFI_modulemap/_/ the repo root is 6 levels up.
cat > "$OUT/MTProtoEngineFFI_modulemap/_/module.modulemap" <<'MM'
module "MTProtoEngineFFI" {
    export *

    header "../../../../../../third-party/mtproto-engine/crates/mtproto-ffi/include/mtproto_engine.h"

}
MM
cp -f "$SRC/crates/mtproto-ffi/include/mtproto_engine.h" "$OUT/include/mtproto_engine.h"
cat > "$OUT/include/module.modulemap" <<'MM'
module MTProtoEngineFFI {
    header "mtproto_engine.h"
    export *
}
MM
cp -f "$CARGO_TARGET_DIR/$TRIPLE/release/libmtproto_engine_ffi.d" "$OUT/mtproto_engine_ffi.d" 2>/dev/null || true

# 5. Verify.
echo "--- LC_BUILD_VERSION (expect platform 6 = MACCATALYST, minos 15.0 for engine objects)"
otool -l "$OUT/libmtproto_engine_ffi.a" | grep -A4 LC_BUILD_VERSION | sort -u
echo "--- other version load commands (must be none):"
otool -l "$OUT/libmtproto_engine_ffi.a" | grep -c LC_VERSION_MIN || true
echo "--- lipo -archs"; lipo -archs "$OUT/libmtproto_engine_ffi.a"
echo "--- key C symbols"
# (nm exits non-zero on archives with symbol-less members; do not let pipefail kill the script)
{ nm -gU "$OUT/libmtproto_engine_ffi.a" 2>/dev/null || true; } | awk '$2=="T"{print $3}' | grep -E '^_mt_(engine|session|buffer|stream)_' | sort -u | tr '\n' ' '; echo
echo "--- verify-ios-link.sh (std copies / aese / sha256h) on the static library"
sh "$SRC/scripts/verify-ios-link.sh" "$OUT/libmtproto_engine_ffi.a" || echo "verify-ios-link.sh exit $?"

END=$(date +%s)
echo "=== $(date) done in $((END-START)) s; outputs in $OUT"
