#!/bin/bash
# Build mozjpeg (third-party/mozjpeg/mozjpeg) for Mac Catalyst (arm64-apple-ios15.0-macabi).
#
# Mirrors third-party/mozjpeg/BUILD (genrule mozjpeg_build) + build-mozjpeg-bazel.sh
# (the macos_arm64 branch, with the target triple changed to macabi and the
# -mmacosx-version-min dropped). Same cmake options, same output layout as bazel-bin:
#   <OUT>/Public/mozjpeg/{turbojpeg.h,jpeglib.h,jmorecfg.h,jconfig.h}
#   <OUT>/Public/mozjpeg/lib/{libjpeg.a,libturbojpeg.a}
#
# Usage: bash catalyst-build/native-scripts/mozjpeg.sh   (no arguments; ~20 s)
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
SRC="$REPO/third-party/mozjpeg/mozjpeg"
WORK="$REPO/catalyst-build/native-work/mozjpeg"
OUT="$REPO/catalyst-build/native/third-party/mozjpeg"
TRIPLE="arm64-apple-ios15.0-macabi"
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"

SDK="$(xcrun --sdk macosx --show-sdk-path)"
CLANG="$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang"

mkdir -p "$WORK" "$OUT/Public/mozjpeg/lib"
LOG="$WORK/build.log"
: > "$LOG"
log() { echo "[mozjpeg.sh] $*" | tee -a "$LOG"; }
T0=$(date +%s)

log "SDK=$SDK"
log "clang=$($CLANG --version | head -1)"
log "cmake=$(cmake --version | head -1)"

# 1. fresh copy of the sources into the scratch dir (never build inside the repo tree)
rm -rf "$WORK/mozjpeg" "$WORK/build"
cp -R "$SRC" "$WORK/mozjpeg"
cp -f "$REPO/third-party/mozjpeg/build-mozjpeg-bazel.sh" "$WORK/build-mozjpeg-bazel.sh.reference"
mkdir -p "$WORK/build"
cd "$WORK/build"

# 2. configure (same as build-mozjpeg-bazel.sh macos_arm64 branch, triple -> macabi)
#    iOS build effective flags were: -Wall -arch arm64 -miphoneos-version-min=13.0 -funwind-tables -O3 -DNDEBUG -isysroot iPhoneOS.sdk
export CFLAGS="-Wall -arch arm64 --target=$TRIPLE -funwind-tables"
export ASMFLAGS="$CFLAGS"   # only used if NEON_INTRINSICS=0 (GAS path); harmless otherwise
export LDFLAGS="--target=$TRIPLE"

cat > toolchain.cmake <<TC
set(CMAKE_SYSTEM_NAME Darwin)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_C_COMPILER $CLANG)
TC

log "configure"
cmake -G"Unix Makefiles" \
  -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake \
  -DCMAKE_OSX_SYSROOT="$SDK" \
  -DPNG_SUPPORTED=FALSE \
  -DENABLE_SHARED=FALSE \
  -DWITH_JPEG8=1 \
  -DBUILD=10000 \
  -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  ../mozjpeg 2>&1 | tee -a "$LOG"

log "build (make -j$JOBS)"
make -j"$JOBS" 2>&1 | tee -a "$LOG"

# 3. copy outputs exactly as the genrule does
for h in turbojpeg.h jpeglib.h jmorecfg.h; do
  cp -f "$WORK/mozjpeg/$h" "$OUT/Public/mozjpeg/$h"
done
cp -f "$WORK/build/jconfig.h" "$OUT/Public/mozjpeg/jconfig.h"
for l in jpeg turbojpeg; do
  cp -f "$WORK/build/lib$l.a" "$OUT/Public/mozjpeg/lib/lib$l.a"
done

# 4. verify (grep -c instead of grep -q: grep -q + pipefail makes nm die of SIGPIPE)
STATUS=0
for l in jpeg turbojpeg; do
  A="$OUT/Public/mozjpeg/lib/lib$l.a"
  log "verify $A"
  log "  lipo -archs: $(lipo -archs "$A")"
  BV="$(otool -l "$A" | grep -A4 LC_BUILD_VERSION | grep -E 'platform|minos' | sort -u | tr -s ' ' | tr '\n' ';')"
  log "  LC_BUILD_VERSION (unique): $BV"
  if [ "$(otool -l "$A" | grep -A4 LC_BUILD_VERSION | grep platform | sort -u | tr -s ' ')" != " platform 6" ]; then
    log "  FAIL: platform is not 6 (Mac Catalyst)"; STATUS=1
  fi
  if [ "$(otool -l "$A" | grep -A4 LC_BUILD_VERSION | grep minos | sort -u | tr -s ' ')" != " minos 15.0" ]; then
    log "  FAIL: minos is not 15.0"; STATUS=1
  fi
  if [ "$(lipo -archs "$A")" != "arm64" ]; then log "  FAIL: arch"; STATUS=1; fi
done
for s in _jpeg_CreateCompress _jpeg_CreateDecompress _jpeg_read_header _jpeg_std_error _jsimd_can_fdct_islow _jsimd_fdct_islow_neon _jsimd_ycc_rgb_convert_neon; do
  if [ "$(nm -g "$OUT/Public/mozjpeg/lib/libjpeg.a" 2>/dev/null | grep -c " T $s\$")" -ge 1 ]; then log "  libjpeg.a defines $s"; else log "  FAIL: libjpeg.a missing $s"; STATUS=1; fi
done
for s in _tjInitCompress _tjInitDecompress _tjCompress2 _tjDecompress2 _tjDecompressHeader3; do
  if [ "$(nm -g "$OUT/Public/mozjpeg/lib/libturbojpeg.a" 2>/dev/null | grep -c " T $s\$")" -ge 1 ]; then log "  libturbojpeg.a defines $s"; else log "  FAIL: libturbojpeg.a missing $s"; STATUS=1; fi
done

log "outputs:"; (cd "$OUT" && find Public -type f | sort | tee -a "$LOG")
log "elapsed: $(( $(date +%s) - T0 )) s"
[ $STATUS -eq 0 ] && log "OK" || { log "VERIFICATION FAILED"; exit 1; }
