#!/bin/bash
# Build SVT-AV1 v4.2.0 (third-party/svt-av1/SVT-AV1, encoder library only) for Mac Catalyst
# (arm64-apple-ios15.0-macabi).
#
# Reproduces the Bazel genrule //third-party/svt-av1:svt_av1_build (third-party/svt-av1/BUILD)
# outside Bazel: copies the vendored SVT-AV1 tree and drives a COPY of the repo's own
# third-party/svt-av1/build-svt-av1-bazel.sh with one extra branch, "macabi_arm64", which is the
# repo's "macos_arm64" branch (macOS SDK sysroot, toolchain.cmake, CMAKE_OSX_ARCHITECTURES=arm64,
# "Unix Makefiles", the same COMMON_ARGS) with
#   CFLAGS "-arch arm64 --target=arm64-apple-macosx14.0 -mmacosx-version-min=14.0 -funwind-tables"
# replaced by
#   CFLAGS "-arch arm64 --target=arm64-apple-ios15.0-macabi -funwind-tables"
# (CXXFLAGS/ASMFLAGS = CFLAGS, as in every Apple branch; the NEON .S files are CMake's ASM
# language and only pick the triple up through ASMFLAGS). CMAKE_OSX_DEPLOYMENT_TARGET is pinned
# empty so CMake cannot add a -mmacosx-version-min of its own: the minimum OS comes from the
# triple only.
#
# Usage: bash catalyst-build/native-scripts/svt-av1.sh      (no arguments; run from anywhere;
#        wipes and rebuilds catalyst-build/native-work/svt-av1/)
# Env:   REPO (default: derived from this script's path)   JOBS (default: hw.ncpu)
#        MACABI_TRIPLE (default arm64-apple-ios15.0-macabi)
#
# Outputs (same bazel-bin-relative layout as the genrule's outs):
#   <REPO>/catalyst-build/native/third-party/svt-av1/Public/svt-av1/{EbConfigMacros,EbDebugMacros,
#       EbSvtAv1,EbSvtAv1Enc,EbSvtAv1ErrorCodes,EbSvtAv1Formats,EbSvtAv1Metadata}.h
#   <REPO>/catalyst-build/native/third-party/svt-av1/Public/svt-av1/lib/libSvtAv1Enc.a
set -euo pipefail

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
LIB=svt-av1
PKG=third-party/svt-av1
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"
export MACABI_TRIPLE="${MACABI_TRIPLE:-arm64-apple-ios15.0-macabi}"

WORK="$REPO/catalyst-build/native-work/$LIB"
OUT="$REPO/catalyst-build/native/$PKG"          # mirrors bazel-bin/third-party/svt-av1

# --- genrule: BUILD_ARCH / BUILD_DIR for this "cpu" --------------------------------
BUILD_ARCH="macabi_arm64"
BUILD_DIR="$WORK/build_${BUILD_ARCH}"

rm -rf "$WORK"
mkdir -p "$BUILD_DIR"
echo "== $LIB macabi build started $(date)  jobs=$JOBS triple=$MACABI_TRIPLE"
echo "   SDK:  $(xcrun --sdk macosx --show-sdk-path)"
echo "   work: $WORK"
echo "   out:  $OUT"
START=$(date +%s)

# --- genrule body: copy script + sources (never build inside the source tree) ------------
cp "$REPO/$PKG/build-svt-av1-bazel.sh" "$BUILD_DIR/"
cp -R "$REPO/$PKG/SVT-AV1" "$BUILD_DIR/"

# --- add the macabi_arm64 branch to the COPY of the repo script ---------------------------
# Inserted right before the linux branch, i.e. after the macos_arm64 branch, which it mirrors.
awk -v triple="$MACABI_TRIPLE" -v jobs="$JOBS" '
/^elif \[ "\$ARCH" = "linux_arm64" \] \|\| \[ "\$ARCH" = "linux_x86_64" \]; then$/ && !done {
  print "elif [ \"$ARCH\" = \"macabi_arm64\" ]; then"
  print "  # Mac Catalyst: the macos_arm64 recipe with the macabi triple and no -m*-version-min."
  print "  PLATFORMDIR=\"$(xcode-select -p)/Platforms/MacOSX.platform\""
  print "  SYSROOT=$(ls -d $PLATFORMDIR/Developer/SDKs/MacOSX*.sdk | head -1)"
  print "  export CFLAGS=\"-arch arm64 --target=" triple " -funwind-tables\""
  print "  export CXXFLAGS=\"$CFLAGS\""
  print "  export ASMFLAGS=\"$CFLAGS\""
  print "  write_apple_toolchain"
  print "  cmake -G\"Unix Makefiles\" -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake -DCMAKE_OSX_SYSROOT=\"$SYSROOT\" -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET= $COMMON_ARGS \"$SOURCE_DIR\""
  print "  JOBS=" jobs
  done = 1
}
{ print }' "$BUILD_DIR/build-svt-av1-bazel.sh" > "$BUILD_DIR/build-svt-av1-bazel.macabi.sh"
grep -q 'macabi_arm64' "$BUILD_DIR/build-svt-av1-bazel.macabi.sh" || { echo "failed to add macabi branch"; exit 1; }

sh "$BUILD_DIR/build-svt-av1-bazel.macabi.sh" "$BUILD_ARCH" "$BUILD_DIR/SVT-AV1" "$BUILD_DIR"

# --- genrule outs ----------------------------------------------------------------------
headers=(EbConfigMacros.h EbDebugMacros.h EbSvtAv1.h EbSvtAv1Enc.h EbSvtAv1ErrorCodes.h EbSvtAv1Formats.h EbSvtAv1Metadata.h)
rm -rf "$OUT/Public"
mkdir -p "$OUT/Public/svt-av1/lib"
for h in "${headers[@]}"; do cp -f "$BUILD_DIR/SVT-AV1/Source/API/$h" "$OUT/Public/svt-av1/$h"; done
cp -f "$BUILD_DIR/out/libSvtAv1Enc.a" "$OUT/Public/svt-av1/lib/libSvtAv1Enc.a"
cp -f "$BUILD_DIR/build/CMakeCache.txt" "$WORK/CMakeCache.txt"
cp -f "$BUILD_DIR/build/toolchain.cmake" "$WORK/toolchain.cmake"

END=$(date +%s)
echo "== build finished in $((END-START)) s"

# --- verification ----------------------------------------------------------------------
A="$OUT/Public/svt-av1/lib/libSvtAv1Enc.a"
echo "== verify $A"
echo "-- lipo -archs: $(lipo -archs "$A")"
echo "-- LC_BUILD_VERSION (unique):"
otool -l "$A" | grep -A4 LC_BUILD_VERSION | sort -u
echo "-- objects with LC_BUILD_VERSION: $(otool -l "$A" | grep -c 'cmd LC_BUILD_VERSION')   objects in archive: $(ar -t "$A" | grep -c '\.o$')   ($(ar -t "$A" | grep -c '\.S\.o') from .S)"
echo "-- stray LC_VERSION_MIN_*: $(otool -l "$A" | grep -c 'cmd LC_VERSION_MIN' || true)"
echo "-- platform of every object (expect a single 'platform 6 / minos 15.0' line):"
otool -l "$A" | grep -A4 'cmd LC_BUILD_VERSION' | grep -E 'platform|minos' | paste - - | sort | uniq -c
echo "-- key symbols:"
nm -gU "$A" | grep -E ' T _(svt_av1_enc_init_handle|svt_av1_enc_init|svt_av1_enc_set_parameter|svt_av1_enc_send_picture|svt_av1_enc_get_packet|svt_av1_enc_release_out_buffer|svt_av1_enc_deinit|svt_av1_enc_deinit_handle|svt_av1_get_version)$' | sort -u
echo "-- compile flags actually used (first C object's flags.make):"
grep -h -m1 '^C_FLAGS' "$BUILD_DIR"/build/Source/Lib/CMakeFiles/*.dir/flags.make 2>/dev/null | head -1 || true
ls -la "$OUT/Public/svt-av1" "$OUT/Public/svt-av1/lib"
