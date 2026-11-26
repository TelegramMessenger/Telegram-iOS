#!/bin/bash
# Build third-party/wallet-engine (Rust + UniFFI 0.32; crate wallet-engine -> libwallet_engine.a) for
# Mac Catalyst (arm64-apple-ios15.0-macabi) with cargo, and (re)generate the Swift/C bindings exactly the
# way //third-party/wallet-engine:wallet_engine_swift_bindings (genrule) does:
#   * static lib: rust_static_library wallet_engine_archive -> crate wallet_engine, crate_root wallet-engine/src/lib.rs,
#     flags -Ccodegen-units=1 -Copt-level=z -Cpanic=abort  (== wallet-engine/Cargo.toml [profile.release]; no LTO)
#   * bindings: HOST cdylib of the same crate + bindgen/apple (uniffi::uniffi_bindgen_swift) run with
#     --swift-sources --headers --modulemap --metadata-no-deps --module-name wallet_engineFFI
#     --modulemap-filename module.modulemap, then Sources/SwiftBindingsPostprocess.rs (Swift 6 Sendable rewrites,
#     trailing-whitespace normalisation of both files). The bindings are platform-neutral.
# Sources are copied out of the repo and built in a scratch dir; nothing in the repo is touched.
# Outputs mirror the bazel-bin layout of the iOS build under catalyst-build/native/third-party/wallet-engine/.
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
PKG="$REPO/third-party/wallet-engine"            # Bazel package //third-party/wallet-engine
WORK="$REPO/catalyst-build/native-work/wallet-engine"
OUT="$REPO/catalyst-build/native/third-party/wallet-engine"
TRIPLE=aarch64-apple-ios-macabi
OB="${BIN:-}"

mkdir -p "$WORK" "$OUT"
echo "=== $(date) wallet-engine macabi build start"
START=$(date +%s)

# 1. Copy the Bazel package out of the repo (BUILD, Sources/, RustEnv/, the upstream wallet-engine/ tree), no target/ dirs.
rm -rf "$WORK/src"
mkdir -p "$WORK/src"
rsync -a --exclude target --exclude 'bazel-*' --exclude .git "$PKG/" "$WORK/src/"
UPSTREAM="$WORK/src/wallet-engine"
cd "$UPSTREAM"
rustc --version; cargo --version
rustup target list --installed | grep -qx "$TRIPLE" || { echo "rust-std for $TRIPLE missing: rustup target add $TRIPLE"; exit 1; }

# 2. Fetch crates (the only steps that may use the network): engine workspace, bindgen/apple, postprocess helper.
cargo fetch --locked --manifest-path "$UPSTREAM/Cargo.toml"
cargo fetch --locked --manifest-path "$UPSTREAM/bindgen/apple/Cargo.toml"
# Sources/SwiftBindingsPostprocess.rs is built by Bazel as rust_binary with @wallet_engine_bindgen_crates//:anyhow
# (Bindgen.Cargo.Bazel.lock: anyhow 1.0.102). Give it a tiny cargo package in the scratch dir.
mkdir -p "$WORK/postprocess"
cat > "$WORK/postprocess/Cargo.toml" <<TOML
[package]
name = "wallet-engine-swift-postprocess"
version = "0.0.0"
edition = "2024"
publish = false

[[bin]]
name = "wallet_engine_swift_postprocess"
path = "../src/Sources/SwiftBindingsPostprocess.rs"

[dependencies]
anyhow = "=1.0.102"
TOML
cargo fetch --manifest-path "$WORK/postprocess/Cargo.toml"

export IPHONEOS_DEPLOYMENT_TARGET=15.0      # macabi min OS is expressed as the iOS version -> LC_BUILD_VERSION minos 15.0
unset MACOSX_DEPLOYMENT_TARGET

# 3. Static library for Mac Catalyst (staticlib only, like rust_static_library; profile.release == Bazel flags).
echo "--- cargo rustc staticlib $TRIPLE"
CARGO_TARGET_DIR="$WORK/target" cargo rustc --package wallet-engine --lib --release --locked --offline \
    --manifest-path "$UPSTREAM/Cargo.toml" --target "$TRIPLE" --crate-type staticlib
LIB="$WORK/target/$TRIPLE/release/libwallet_engine.a"
ls -la "$LIB"

# 4. HOST cdylib (what the genrule feeds to the bindgen; only its UniFFI metadata is read).
echo "--- cargo rustc host cdylib"
CARGO_TARGET_DIR="$WORK/target-host" cargo rustc --package wallet-engine --lib --release --locked --offline \
    --manifest-path "$UPSTREAM/Cargo.toml" --crate-type cdylib
DYLIB="$WORK/target-host/release/libwallet_engine.dylib"
ls -la "$DYLIB"

# 5. Bindgen + postprocess binaries (host).
echo "--- build bindgen/apple and postprocess"
CARGO_TARGET_DIR="$WORK/target-bindgen" cargo build --release --locked --offline --manifest-path "$UPSTREAM/bindgen/apple/Cargo.toml"
BINDGEN="$WORK/target-bindgen/release/wallet-engine-apple-bindgen"
CARGO_TARGET_DIR="$WORK/target-postprocess" cargo build --release --offline --manifest-path "$WORK/postprocess/Cargo.toml"
POSTPROCESS="$WORK/target-postprocess/release/wallet_engine_swift_postprocess"

# 6. Generate the raw Swift/C bindings (same invocation as the genrule; cwd = upstream root so cargo metadata finds uniffi.toml).
GEN="$WORK/swift-bindings-generated"
rm -rf "$GEN"; mkdir -p "$GEN"
( cd "$UPSTREAM" && CARGO="$(command -v cargo)" CARGO_NET_OFFLINE=true "$BINDGEN" \
    --swift-sources --headers --modulemap --metadata-no-deps \
    --module-name wallet_engineFFI --modulemap-filename module.modulemap \
    "$DYLIB" "$GEN" )
ls -la "$GEN"

# 7. Postprocess into Generated/ (the genrule's declared outs).
rm -rf "$WORK/Generated"
"$POSTPROCESS" "$GEN/WalletEngineFFI.swift" "$WORK/Generated/WalletEngineFFI.swift" \
               "$GEN/wallet_engineFFI.h"    "$WORK/Generated/wallet_engineFFI.h"

# 8. Lay out like bazel-bin/third-party/wallet-engine (iOS build).
rm -rf "$OUT/Generated" "$OUT/swift-bindings-generated" "$OUT/wallet_engine_ffi_modulemap"
mkdir -p "$OUT/Generated" "$OUT/swift-bindings-generated" "$OUT/wallet_engine_ffi_modulemap/_"
cp -f "$LIB" "$OUT/libwallet_engine.a"
cp -f "$WORK/Generated/WalletEngineFFI.swift" "$WORK/Generated/wallet_engineFFI.h" "$OUT/Generated/"
cp -f "$GEN/WalletEngineFFI.swift" "$GEN/wallet_engineFFI.h" "$GEN/module.modulemap" "$OUT/swift-bindings-generated/"
cp -f "$WORK/target/$TRIPLE/release/libwallet_engine.d" "$OUT/wallet_engine.d" 2>/dev/null || true
# objc_library(wallet_engine_ffi, module_name = wallet_engineFFI) modulemap: Bazel points at Generated/wallet_engineFFI.h
# by a relative path; from $OUT/wallet_engine_ffi_modulemap/_/ that header is two levels up.
cat > "$OUT/wallet_engine_ffi_modulemap/_/module.modulemap" <<'MM'
module "wallet_engineFFI" {
    export *

    header "../../Generated/wallet_engineFFI.h"

}
MM

# 9. Compare the regenerated bindings with the iOS build's (platform-neutral, must be identical).
if [ -n "$OB" ] && [ -d "$OB/third-party/wallet-engine/Generated" ]; then
  echo "--- diff against iOS bazel-bin Generated/ (expect no output)"
  for f in Generated/WalletEngineFFI.swift Generated/wallet_engineFFI.h \
           swift-bindings-generated/WalletEngineFFI.swift swift-bindings-generated/wallet_engineFFI.h swift-bindings-generated/module.modulemap; do
    if cmp -s "$OB/third-party/wallet-engine/$f" "$OUT/$f"; then echo "identical: $f"; else echo "DIFFERS: $f"; diff "$OB/third-party/wallet-engine/$f" "$OUT/$f" | head -20; fi
  done
fi

# 10. Verify the Mach-O.
echo "--- LC_BUILD_VERSION (expect platform 6 = MACCATALYST, minos 15.0)"
otool -l "$OUT/libwallet_engine.a" | grep -A4 LC_BUILD_VERSION | sort -u
echo "--- LC_VERSION_MIN_* count (must be 0):"; otool -l "$OUT/libwallet_engine.a" | grep -c LC_VERSION_MIN || true
echo "--- lipo -archs"; lipo -archs "$OUT/libwallet_engine.a"
echo "--- key symbols"
{ nm -gU "$OUT/libwallet_engine.a" 2>/dev/null || true; } | awk '$2=="T"{print $3}' > "$WORK/symbols.txt"
echo "exported T symbols: $(wc -l < "$WORK/symbols.txt")"
echo "uniffi_wallet_engine_*: $(grep -c '^_uniffi_wallet_engine_' "$WORK/symbols.txt")   ffi_wallet_engine_*: $(grep -c '^_ffi_wallet_engine_' "$WORK/symbols.txt")"
grep -Em5 '^_(ffi_wallet_engine_rustbuffer_alloc|ffi_wallet_engine_uniffi_contract_version|uniffi_wallet_engine_checksum_)' "$WORK/symbols.txt"
echo "--- every FFI function declared in the header is defined in the archive?"
grep -oE '\b(uniffi|ffi)_wallet_engine_[A-Za-z0-9_]+\(' "$OUT/Generated/wallet_engineFFI.h" | tr -d '(' | sort -u > "$WORK/header-fns.txt"
sed 's/^_//' "$WORK/symbols.txt" | sort -u > "$WORK/lib-fns.txt"
MISSING=$(comm -23 "$WORK/header-fns.txt" "$WORK/lib-fns.txt" | wc -l | tr -d ' ')
echo "header functions: $(wc -l < "$WORK/header-fns.txt"), missing from archive: $MISSING"
if [ "$MISSING" != 0 ]; then
  comm -23 "$WORK/header-fns.txt" "$WORK/lib-fns.txt" >&2
  exit 1
fi

END=$(date +%s)
echo "=== $(date) done in $((END-START)) s; outputs in $OUT"
