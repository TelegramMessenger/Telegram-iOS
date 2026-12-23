#!/bin/bash
# Build libjxl (+ bundled brotli, highway) for Mac Catalyst (arm64-apple-ios15.0-macabi).
#
# Adapted copy of third-party/libjxl/build-libjxl-bazel.sh (macos_arm64 branch) +
# the genrule //third-party/libjxl:libjxl_build (third-party/libjxl/BUILD), with the
# target triple changed to arm64-apple-ios15.0-macabi and the macOS SDK as sysroot.
# Reproduces the genrule's `outs` under catalyst-build/native/third-party/libjxl/Public.
#
# Usage: bash catalyst-build/native-scripts/libjxl.sh [--clean]
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
SRC_DIR="$REPO/third-party/libjxl/libjxl"
WORK="$REPO/catalyst-build/native-work/libjxl"
OUT="$REPO/catalyst-build/native/third-party/libjxl"
JOBS=${JOBS:-$(getconf _NPROCESSORS_ONLN)}

TRIPLE=arm64-apple-ios15.0-macabi
SDK=$(xcrun --sdk macosx --show-sdk-path)
IOSS="$SDK/System/iOSSupport"
TOOLCHAIN="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain"
CC_BIN="$TOOLCHAIN/usr/bin/clang"
CXX_BIN="$TOOLCHAIN/usr/bin/clang++"

if [ "${1:-}" = "--clean" ]; then rm -rf "$WORK"; fi
mkdir -p "$WORK"

# 1. Copy sources out of the repo (never build inside the source tree).
if [ ! -d "$WORK/libjxl" ]; then
  echo "[libjxl] copying sources -> $WORK/libjxl"
  cp -R "$SRC_DIR" "$WORK/libjxl"
fi

# 2. Flags: repo script uses "-Wall -arch arm64 --target=<triple> -funwind-tables".
#    Catalyst: the target triple selects the iOSSupport (UIKit-side) headers via the macOS SDK;
#    libjxl/brotli/highway only use libc/libc++ so no -iframework is needed, but we add the
#    Catalyst include dirs exactly as the known-good macabi clang flags do.
export CFLAGS="-Wall -arch arm64 --target=$TRIPLE -isysroot $SDK -iframework $IOSS/System/Library/Frameworks -isystem $IOSS/usr/include -funwind-tables"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="--target=$TRIPLE -isysroot $SDK"

CMAKE_OPTIONS="-DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF -DJPEGXL_ENABLE_BENCHMARK=0 -DJPEGXL_ENABLE_FUZZERS=0 -DJPEGXL_ENABLE_TOOLS=0 -DJPEGXL_ENABLE_JPEGLI=0 -DJPEGXL_ENABLE_DOXYGEN=0 -DJPEGXL_ENABLE_MANPAGES=0 -DJPEGXL_ENABLE_BENCHMARK=0 -DJPEGXL_ENABLE_EXAMPLES=0 -DJPEGXL_BUNDLE_LIBPNG=0 -DJPEGXL_ENABLE_JNI=0 -DJPEGXL_ENABLE_SJPEG=0 -DJPEGXL_ENABLE_OPENEXR=0 -DJPEGXL_ENABLE_TRANSCODE_JPEG=0 -DJPEGXL_STATIC=1 -DJPEGXL_ENABLE_BOXES=0"

BUILD="$WORK/build"
rm -rf "$BUILD"
mkdir -p "$BUILD"
cd "$BUILD"

cat > toolchain.cmake <<TC
set(CMAKE_SYSTEM_NAME Darwin)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER $CC_BIN)
set(CMAKE_CXX_COMPILER $CXX_BIN)
set(CMAKE_OSX_ARCHITECTURES arm64)
# Do not let CMake inject -mmacosx-version-min (would conflict with the macabi triple).
set(CMAKE_OSX_DEPLOYMENT_TARGET "" CACHE STRING "" FORCE)
# Cross-compiling: do not try to run test binaries.
set(CMAKE_CROSSCOMPILING TRUE)
TC

START=$(date +%s)
echo "[libjxl] cmake configure"
cmake -G Ninja -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake -DCMAKE_OSX_SYSROOT="$SDK" $CMAKE_OPTIONS "$WORK/libjxl"
echo "[libjxl] build (jobs=$JOBS)"
ninja -j"$JOBS" jxl-static brotlicommon brotlidec brotlienc hwy
END=$(date +%s)
echo "[libjxl] built in $((END-START))s"

# 3. Reproduce the genrule outs: Public/jxl/*.h + Public/jxl/lib/*.a
HEADERS="codestream_header.h cms_interface.h color_encoding.h decode_cxx.h decode.h encode_cxx.h encode.h jxl_export.h jxl_threads_export.h memory_manager.h parallel_runner.h stats.h types.h version.h"
mkdir -p "$OUT/Public/jxl/lib"
for h in $HEADERS; do
  cp -f "$BUILD/lib/include/jxl/$h" "$OUT/Public/jxl/$h"
done
cp -f "$BUILD/lib/libjxl.a"                       "$OUT/Public/jxl/lib/libjxl.a"
cp -f "$BUILD/third_party/brotli/libbrotlicommon.a" "$OUT/Public/jxl/lib/libbrotlicommon.a"
cp -f "$BUILD/third_party/brotli/libbrotlidec.a"    "$OUT/Public/jxl/lib/libbrotlidec.a"
cp -f "$BUILD/third_party/brotli/libbrotlienc.a"    "$OUT/Public/jxl/lib/libbrotlienc.a"
cp -f "$BUILD/third_party/highway/libhwy.a"         "$OUT/Public/jxl/lib/libhwy.a"

# 4. Verify platform/minos/arch.
echo "[libjxl] verification"
for a in "$OUT"/Public/jxl/lib/*.a; do
  echo "== $a"; lipo -archs "$a"
  otool -l "$a" | grep -A4 LC_BUILD_VERSION | grep -E 'platform|minos' | sort -u
done
echo "[libjxl] outputs in $OUT"
