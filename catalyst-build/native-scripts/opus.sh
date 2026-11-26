#!/bin/sh
# Build opus 1.6.1 for Mac Catalyst (arm64-apple-ios15.0-macabi).
#
# Adapted from third-party/opus/build-opus-bazel.sh (macos_arm64 branch) and the
# //third-party/opus:opus_build genrule in third-party/opus/BUILD: same configure
# options, same -Os -g -fPIE, same --host=arm-apple-darwin20 cross triple; only the
# clang --target is changed to the Catalyst triple, -isysroot points at the macOS SDK,
# and -miphoneos-version-min is dropped (the min OS lives in the macabi triple).
#
# Usage: sh opus.sh            (one command, reproducible; wipes the work dir first)
# Env:   REPO (default the repository containing this script), JOBS (default nproc)

set -eux

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
LIB=opus
PKG=third-party/opus
TARBALL="$REPO/$PKG/opus-1.6.1.tar.gz"

WORK="$REPO/catalyst-build/native-work/$LIB"
OUT="$REPO/catalyst-build/native/$PKG"          # mirrors bazel-bin/third-party/opus
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN || echo 8)}"

TRIPLE="arm64-apple-ios15.0-macabi"
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
CC_BIN="$(xcrun --sdk macosx -f clang)"

# USE_WEIGHTS_FILE as in third-party/opus/build-opus-bazel.sh: no neural weights in the library; DRED loads them from
# the :opus_dnn_weights blob.
OPT_CFLAGS="-Os -g -DUSE_WEIGHTS_FILE"
OPT_LDFLAGS=""

rm -rf "$WORK"
mkdir -p "$WORK"
cp "$TARBALL" "$WORK/"

# Same layout as the genrule's BUILD_DIR: src/, built/ (prefix), Public/ (unused -I/-L dirs).
SRCDIR="$WORK/src"
INTERDIR="$WORK/built"
OUTPUTDIR="$WORK/Public"
mkdir -p "$SRCDIR" "$INTERDIR" "$OUTPUTDIR/include" "$OUTPUTDIR/lib"

START=$(date +%s)
tar zxf "$WORK/opus-1.6.1.tar.gz" -C "$SRCDIR"
cd "$SRCDIR"/opus-*

EXTRA_CFLAGS="-arch arm64 --target=$TRIPLE"
EXTRA_CONFIG="--host=arm-apple-darwin20"

./configure --disable-shared --enable-static --with-pic --disable-extra-programs --disable-doc --disable-asm --enable-intrinsics --enable-dred ${EXTRA_CONFIG} \
  --prefix="${INTERDIR}" \
  CC="$CC_BIN" \
  LDFLAGS="${OPT_LDFLAGS} -fPIE --target=$TRIPLE -isysroot ${SDK_PATH} -L${OUTPUTDIR}/lib" \
  CFLAGS="${EXTRA_CFLAGS} ${OPT_CFLAGS} -fPIE -I${OUTPUTDIR}/include -isysroot ${SDK_PATH}"

make -j"$JOBS"
make install
END=$(date +%s)

# Reproduce the genrule's declared outs under catalyst-build/native/<package>/.
mkdir -p "$OUT/Public/opus/lib"
for h in opus.h opus_defines.h opus_multistream.h opus_projection.h opus_types.h; do
  cp -f "$INTERDIR/include/opus/$h" "$OUT/Public/opus/$h"
done
cp -f "$INTERDIR/lib/libopus.a" "$OUT/Public/opus/lib/libopus.a"

echo "opus build+install took $((END-START))s"
echo "--- verification ---"
lipo -archs "$OUT/Public/opus/lib/libopus.a"
otool -l "$OUT/Public/opus/lib/libopus.a" | grep -A4 LC_BUILD_VERSION | sort -u
nm -g "$OUT/Public/opus/lib/libopus.a" | grep -E ' T _(opus_encoder_create|opus_decoder_create|opus_encode|opus_decode|opus_multistream_encoder_create|opus_projection_encoder_create|opus_get_version_string)$'
