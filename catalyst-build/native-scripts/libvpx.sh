#!/bin/bash
# Build libvpx for Mac Catalyst (arm64-apple-ios15.0-macabi).
#
# Reproduces the //third-party/libvpx:libvpx_build genrule (third-party/libvpx/BUILD)
# outside Bazel: copies the vendored libvpx tree, applies
# 0001-Support-arm64-simulator.patch, and drives a copy of the repo's own
# build-libvpx-bazel.sh with one extra branch, "macabi_arm64", which is the repo's
# "macos_arm64" branch (configure --target=arm64-darwin22-gcc: macOS SDK sysroot,
# -arch arm64, NO -mmacosx-version-min) plus the Catalyst clang triple injected
# through env CFLAGS/LDFLAGS (libvpx's configure appends to those, never resets them,
# so every configure probe, every object and the tiny_ssim link run as macabi).
# Configure options, dist step, VPX.framework header assembly and the per-target
# vpx_config.h selection are the genrule's, unchanged.
#
# Usage: bash libvpx.sh          (one command; wipes and rebuilds the work dir)
# Env:   REPO  (default the repository containing this script)
#        JOBS  (default: number of CPUs)   MACABI_TRIPLE (default arm64-apple-ios15.0-macabi)
#
# Outputs (same bazel-bin-relative paths as the genrule's outs):
#   $REPO/catalyst-build/native/third-party/libvpx/Public/vpx/{12 headers, vpx_config.h, libVPX.a}

set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
LIB=libvpx
PKG=third-party/libvpx
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"
export MACABI_TRIPLE="${MACABI_TRIPLE:-arm64-apple-ios15.0-macabi}"

WORK="$REPO/catalyst-build/native-work/$LIB"
OUT="$REPO/catalyst-build/native/$PKG"          # mirrors bazel-bin/third-party/libvpx

# --- genrule: BUILD_ARCH / PLATFORM_HEADER_DIR for this "cpu" -------------------
BUILD_ARCH="macabi_arm64"
PLATFORM_HEADER_DIR="arm64-darwin22-gcc"
BUILD_DIR="$WORK/build_${BUILD_ARCH}"

rm -rf "$WORK"
mkdir -p "$BUILD_DIR"
echo "== libvpx macabi build started $(date)  jobs=$JOBS triple=$MACABI_TRIPLE"
START=$(date +%s)

# (yasm is a genrule tool used only by x86 targets; arm64 libvpx needs no assembler.)

cp "$REPO/$PKG/build-libvpx-bazel.sh" "$BUILD_DIR/"
cp "$REPO/$PKG/0001-Support-arm64-simulator.patch" "$BUILD_DIR/"
cp -R "$REPO/$PKG/libvpx" "$BUILD_DIR/"

pushd "$BUILD_DIR/libvpx" >/dev/null
patch -p1 < ../0001-Support-arm64-simulator.patch
popd >/dev/null

# --- add the macabi_arm64 branch to the COPY of the repo script ------------------
# Inserted right after the macos_arm64 branch (the only one that exports SDKROOT).
awk -v triple="$MACABI_TRIPLE" '
{ print }
/^  export SDKROOT=\$\(xcrun --sdk macosx --show-sdk-path\)$/ && !done {
  print "elif [ \"$ARCH\" = \"macabi_arm64\" ]; then"
  print "  # Mac Catalyst: macOS configure target, clang retargeted to the macabi triple."
  print "  TARGETS=\"arm64-darwin22-gcc\""
  print "  LIPO=$(xcrun -sdk macosx -find lipo)"
  print "  export SDKROOT=$(xcrun --sdk macosx --show-sdk-path)"
  print "  export CFLAGS=\"--target=" triple " ${CFLAGS:-}\""
  print "  export CXXFLAGS=\"--target=" triple " ${CXXFLAGS:-}\""
  print "  export LDFLAGS=\"--target=" triple " ${LDFLAGS:-}\""
  print "  # arm*-darwin-* (iOS) never soft-enables libyuv; the generic branch does. libyuv is"
  print "  # only used by vpxenc/vpxdec/examples (not built) -- disable it so vpx_config.h is"
  print "  # byte-identical to the iOS genrule output."
  print "  EXTRA_CONFIGURE_ARGS=\"--disable-libyuv\""
  done = 1
}' "$BUILD_DIR/build-libvpx-bazel.sh" > "$BUILD_DIR/build-libvpx-bazel.macabi.sh"
grep -q 'macabi_arm64' "$BUILD_DIR/build-libvpx-bazel.macabi.sh" || { echo "failed to add macabi branch"; exit 1; }

mkdir -p "$BUILD_DIR/Public/libvpx"

# The repo script runs a bare "make dist"; MAKEFLAGS parallelises it.
# (--disable-libyuv is appended by the macabi branch via EXTRA_CONFIGURE_ARGS, see above.)
MAKEFLAGS="-j$JOBS" bash "$BUILD_DIR/build-libvpx-bazel.macabi.sh" "$BUILD_ARCH" "$BUILD_DIR/libvpx" "$BUILD_DIR"

# --- genrule outs ----------------------------------------------------------------
mkdir -p "$OUT/Public/vpx"
for h in vp8.h vp8cx.h vp8dx.h vpx_codec.h vpx_decoder.h vpx_encoder.h vpx_frame_buffer.h \
         vpx_image.h vpx_integer.h vpx_version.h vpx_ext_ratectrl.h vpx_tpl.h; do
  cp -f "$BUILD_DIR/VPX.framework/Headers/vpx/$h" "$OUT/Public/vpx/$h"
done
cp -f "$BUILD_DIR/VPX.framework/VPX" "$OUT/Public/vpx/libVPX.a"
cp -f "$BUILD_DIR/VPX.framework/Headers/vpx/$PLATFORM_HEADER_DIR/vpx_config.h" "$OUT/Public/vpx/vpx_config.h"

END=$(date +%s)
echo "== build finished in $((END-START)) s"

# --- verification ----------------------------------------------------------------
A="$OUT/Public/vpx/libVPX.a"
echo "== lipo -archs: $(lipo -archs "$A")"
echo "== LC_BUILD_VERSION (unique):"
otool -l "$A" | grep -A4 LC_BUILD_VERSION | sort -u
# lipo -create wraps the single arm64 archive in a universal header; thin it for ar/nm.
THIN="$WORK/libVPX-thin.a"; lipo -thin arm64 "$A" -output "$THIN"
echo "== objects with LC_BUILD_VERSION: $(otool -l "$A" | grep -c 'cmd LC_BUILD_VERSION')   objects in archive: $(ar t "$THIN" | grep -c '\.o$')"
echo "== stray LC_VERSION_MIN_*: $(otool -l "$A" | grep -c 'cmd LC_VERSION_MIN' || true)"
echo "== platform of every object (expect a single line 'platform 6 / minos 15.0'):"
otool -l "$A" | grep -A4 'cmd LC_BUILD_VERSION' | grep -E 'platform|minos' | paste - - | sort | uniq -c
echo "== key symbols:"
nm "$A" | grep -E ' T _(vpx_codec_vp8_cx|vpx_codec_vp9_cx|vpx_codec_vp8_dx|vpx_codec_vp9_dx|vpx_codec_dec_init_ver|vpx_codec_enc_init_ver|vpx_codec_decode|vpx_codec_encode|vpx_codec_version_str|vpx_img_alloc)$' | sort -u
echo "== NEON objects in archive: $(ar t "$THIN" | grep -c '_neon')   NEON symbols: $(nm "$THIN" | grep -c '_neon')"
ls -la "$OUT/Public/vpx"
