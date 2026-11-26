#!/bin/bash
# Build dav1d 1.5.0 (third-party/dav1d/dav1d) for Mac Catalyst (arm64-apple-ios15.0-macabi).
#
# Reproduces the Bazel genrule //third-party/dav1d:dav1d_build (third-party/dav1d/BUILD:37-117)
# and the macos_arm64 branch of third-party/dav1d/build-dav1d-bazel.sh (L21-54), with the
# -mmacosx-version-min=14.0 flags replaced by --target=arm64-apple-ios15.0-macabi.
#
# Outputs (same bazel-bin-relative layout as the genrule's outs):
#   <REPO>/catalyst-build/native/third-party/dav1d/Public/vcs_version.h
#   <REPO>/catalyst-build/native/third-party/dav1d/Public/{dav1d,common,compat}/... (15 headers)
#   <REPO>/catalyst-build/native/third-party/dav1d/Public/dav1d/lib/libdav1d.a
#
# Usage: bash catalyst-build/native-scripts/dav1d.sh        (no arguments; run from anywhere)
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
SRC="$REPO/third-party/dav1d/dav1d"
WORK="$REPO/catalyst-build/native-work/dav1d"
OUT="$REPO/catalyst-build/native/third-party/dav1d"
TARGET="arm64-apple-ios15.0-macabi"
MIN_OS="15.0"

DEVELOPER_DIR="$(xcode-select -p)"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

# Same meson options as build-dav1d-bazel.sh L9
MESON_OPTIONS="--buildtype=release --default-library=static -Denable_tools=false -Denable_tests=false"

echo "== dav1d for Mac Catalyst"
echo "   SDK:    $SDK"
echo "   target: $TARGET"
echo "   work:   $WORK"
echo "   out:    $OUT"
START=$(date +%s)

rm -rf "$WORK"
mkdir -p "$WORK"

# Copy sources out of the repo (never build inside the source tree). The genrule does `cp -R` too.
cp -R "$SRC" "$WORK/dav1d"

# Cross file: build-dav1d-bazel.sh macos_arm64 template with the macabi triple.
CROSSFILE="$WORK/dav1d/package/crossfiles/arm64-MacCatalyst-custom.meson"
cat > "$CROSSFILE" << MESONEOF
[binaries]
c = ['clang', '-arch', 'arm64', '-isysroot', '$SDK']
cpp = ['clang++', '-arch', 'arm64', '-isysroot', '$SDK']
objc = ['clang', '-arch', 'arm64', '-isysroot', '$SDK']
objcpp = ['clang++', '-arch', 'arm64', '-isysroot', '$SDK']
ar = 'ar'
strip = 'strip'

[built-in options]
c_args = ['--target=$TARGET']
cpp_args = ['--target=$TARGET']
c_link_args = ['--target=$TARGET']
cpp_link_args = ['--target=$TARGET']
objc_args = ['--target=$TARGET']
objcpp_args = ['--target=$TARGET']

[properties]
root = '$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer'
needs_exe_wrapper = true

[host_machine]
system = 'darwin'
subsystem = 'ios'
kernel = 'xnu'
cpu_family = 'aarch64'
cpu = 'arm64'
endian = 'little'
MESONEOF
cp "$CROSSFILE" "$WORK/arm64-MacCatalyst-custom.meson"   # keep a copy next to the logs

cd "$WORK/dav1d"
rm -rf build
mkdir build
cd build
meson setup .. --cross-file="../package/crossfiles/arm64-MacCatalyst-custom.meson" $MESON_OPTIONS \
    2>&1 | tee "$WORK/meson-setup.log"
ninja -j"${JOBS:-$(getconf _NPROCESSORS_ONLN)}" 2>&1 | tee "$WORK/ninja.log"

# ---- Install into the bazel-bin-relative layout (BUILD:4-28, 100-113) ----
generated_headers=(vcs_version.h)
headers=(
    compat/msvc/stdatomic.h
    compat/gcc/stdatomic.h
    compat/getopt.h
    common/dump.h
    common/frame.h
    common/bitdepth.h
    common/attributes.h
    common/validate.h
    common/intops.h
    dav1d/picture.h
    dav1d/version.h
    dav1d/data.h
    dav1d/headers.h
    dav1d/common.h
    dav1d/dav1d.h
)
libs=(dav1d)

rm -rf "$OUT/Public"
mkdir -p "$OUT/Public/dav1d/lib" "$OUT/Public/compat/msvc" "$OUT/Public/compat/gcc" "$OUT/Public/common"
for h in "${generated_headers[@]}"; do cp -f "$WORK/dav1d/build/include/$h" "$OUT/Public/$h"; done
for h in "${headers[@]}"; do cp -f "$WORK/dav1d/include/$h" "$OUT/Public/$h"; done
for l in "${libs[@]}"; do cp -f "$WORK/dav1d/build/src/lib$l.a" "$OUT/Public/dav1d/lib/lib$l.a"; done
cp -f "$WORK/dav1d/build/config.h" "$WORK/config.h"

END=$(date +%s)
echo "== done in $((END-START)) s"

# ---- Verification ----
LIB="$OUT/Public/dav1d/lib/libdav1d.a"
echo "== verify $LIB"
echo "-- lipo -archs: $(lipo -archs "$LIB")"
echo "-- LC_BUILD_VERSION (unique):"
otool -l "$LIB" | grep -A4 LC_BUILD_VERSION | sort -u
echo "-- any LC_VERSION_MIN_* (should be none):"
otool -l "$LIB" | grep -c 'LC_VERSION_MIN' || true
echo "-- members: $(ar -t "$LIB" | wc -l | tr -d ' ') total, $(ar -t "$LIB" | grep -c '\.S\.o') from .S"
echo "-- key symbols:"
nm -gU "$LIB" | grep -E ' T _(dav1d_open|dav1d_close|dav1d_send_data|dav1d_get_picture|dav1d_default_settings|dav1d_version|dav1d_parse_sequence_header|dav1d_flush|dav1d_get_cpu_flags_arm)$'
echo "-- asm symbols (sample):"
nm -gU "$LIB" | grep -E ' T _dav1d_.*_neon$' | wc -l | tr -d ' '
