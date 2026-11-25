#!/bin/sh
# Mac Catalyst (arm64-apple-ios15.0-macabi) build of libwebp for the Telegram
# Catalyst experiment. Reproduces //third-party/webp:webp_build (third-party/webp/BUILD +
# build-webp-bazel.sh, "macos_arm64" branch) with the target triple changed to macabi.
#
# Usage: sh catalyst-build/native-scripts/webp.sh            (one command, no args)
# Outputs (same bazel-bin-relative layout as the genrule's outs):
#   catalyst-build/native/third-party/webp/Public/webp/{decode,encode,types}.h
#   catalyst-build/native/third-party/webp/Public/webp/lib/{libwebp,libsharpyuv}.a
set -ex

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
SRC="$REPO/third-party/webp/libwebp"                       # libwebp @ c1ffd9ac7593894c40a1de99d03f0b7af8af2577 (per BUILD)
WORK="$REPO/catalyst-build/native-work/webp"
OUT="$REPO/catalyst-build/native/third-party/webp"
TRIPLE="${TRIPLE:-arm64-apple-ios15.0-macabi}"
SDK="$(xcrun --sdk macosx --show-sdk-path)"
CLANG="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang"

# Same COMMON_ARGS as build-webp-bazel.sh
COMMON_ARGS="-DWEBP_LINK_STATIC=1 -DWEBP_BUILD_CWEBP=0 -DWEBP_BUILD_DWEBP=0 -DWEBP_BUILD_IMG2WEBP=0 -DWEBP_BUILD_ANIM_UTILS=0 -DWEBP_BUILD_GIF2WEBP=0 -DWEBP_BUILD_VWEBP=0 -DWEBP_BUILD_WEBPINFO=0 -DWEBP_BUILD_LIBWEBPMUX=0 -DWEBP_BUILD_WEBPMUX=0 -DWEBP_BUILD_EXTRAS=0"

# Scratch dir: copy sources out of the repo tree (never build inside it), like the genrule does.
rm -rf "$WORK"
mkdir -p "$WORK"
cp -R "$SRC" "$WORK/libwebp"
mkdir -p "$WORK/build"
cd "$WORK/build"

# build-webp-bazel.sh macos_arm64 uses: -Wall -arch arm64 --target=arm64-apple-macosx14.0 -mmacosx-version-min=14.0 -funwind-tables
# macabi: same, triple swapped, no -m*-version-min (the min OS lives in the triple).
export CFLAGS="-Wall -arch arm64 --target=$TRIPLE -funwind-tables"
export LDFLAGS="--target=$TRIPLE"
unset MACOSX_DEPLOYMENT_TARGET IPHONEOS_DEPLOYMENT_TARGET   # never let CMake inject a -mmacosx-version-min

cat > toolchain.cmake <<EOT
set(CMAKE_SYSTEM_NAME Darwin)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER $CLANG)
EOT

cmake -G "Unix Makefiles" -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake -DCMAKE_OSX_SYSROOT="$SDK" $COMMON_ARGS ../libwebp
make -j"${JOBS:-$(getconf _NPROCESSORS_ONLN)}"

# Install exactly the genrule's outs.
mkdir -p "$OUT/Public/webp/lib"
for h in decode.h encode.h types.h; do
  cp -f "$WORK/libwebp/src/webp/$h" "$OUT/Public/webp/$h"
done
for l in webp sharpyuv; do
  cp -f "$WORK/build/lib$l.a" "$OUT/Public/webp/lib/lib$l.a"
done

# Verify: platform 6 (Mac Catalyst) / minos 15.0, arm64 only.
for l in webp sharpyuv; do
  f="$OUT/Public/webp/lib/lib$l.a"
  echo "== $f"
  lipo -archs "$f"
  otool -l "$f" | grep -A4 LC_BUILD_VERSION | sort -u
  if otool -l "$f" | grep -A4 LC_BUILD_VERSION | grep -q 'platform 2'; then echo "ERROR: iOS-device object in $f"; exit 1; fi
  otool -l "$f" | grep -A4 LC_BUILD_VERSION | grep -q 'platform 6' || { echo "ERROR: no Mac Catalyst objects in $f"; exit 1; }
done
echo "libwebp macabi build OK -> $OUT"
