#!/bin/bash
# Build ffmpeg 8.1.2 for Mac Catalyst (arm64-apple-ios15.0-macabi).
#
# Reproduces the //submodules/ffmpeg:libffmpeg_build genrule (submodules/ffmpeg/BUILD) and the
# darwin branch of submodules/ffmpeg/Sources/FFMpeg/build-ffmpeg-bazel.sh (lines 40-56, 60, 67,
# 143, 160-170, 201-216, 221-222, 250-268) for ONE arch. Differences from the ios arm64 build:
#   * CC = "xcrun -sdk macosx clang" (was iphoneos), with an explicit -isysroot to the macOS SDK;
#   * CFLAGS/LDFLAGS carry "--target=arm64-apple-ios15.0-macabi" instead of "-mios-version-min=13.0"
#     (the sim/macos branches of the repo script pass --target= the same way); no -m*-version-min
#     flag anywhere, the min OS comes from the triple;
#   * the libvpx/opus/dav1d inputs are the macabi builds under catalyst-build/native/third-party/,
#     staged into FFMpegSource/lib{vpx,opus,dav1d}/{include,lib} exactly like the genrule does;
#   * VARIANT=release (what the genrule uses for ios_arm64), i.e. --disable-debug.
#   * one source patch (ffmpeg-patches/0001-*.patch): libavcodec/videotoolbox.c uses the Metal
#     CVPixelBuffer compatibility key on Catalyst, where both OpenGL(ES) keys are unavailable.
# Everything else (configure options, codec lists, pkg-config shim, gas-preprocessor for the arm64
# NEON asm, GASPP_FIX_XCODE5=1) is identical.
#
# Usage: bash ffmpeg.sh        (one command, reproducible; wipes the work dir first)
# Env:   REPO (default the repository containing this script), JOBS (default nproc)
# Needs: catalyst-build/native/third-party/{libvpx,opus,dav1d}/Public already built for macabi.

set -eux

REPO="${REPO:-$(cd "$(dirname "$0")/../.." && pwd)}"
LIB=ffmpeg
PKG=submodules/ffmpeg
FF_VERSION="8.1.2"

NATIVE="$REPO/catalyst-build/native"
WORK="$REPO/catalyst-build/native-work/$LIB"
OUT="$NATIVE/$PKG"                                 # mirrors bazel-bin/submodules/ffmpeg
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN || echo 8)}"

TRIPLE="arm64-apple-ios15.0-macabi"
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"

for dep in libvpx/Public/vpx/libVPX.a opus/Public/opus/lib/libopus.a dav1d/Public/dav1d/lib/libdav1d.a; do
  test -f "$NATIVE/third-party/$dep" || { echo "missing macabi dependency $NATIVE/third-party/$dep"; exit 1; }
done

START=$(date +%s)
rm -rf "$WORK"
mkdir -p "$WORK"

# ---- genrule staging: cp -R Sources/FFMpeg -> FFMpegSource, then lib{vpx,opus,dav1d}/{include,lib}
SOURCE_PATH="$WORK/FFMpegSource"
cp -R "$REPO/$PKG/Sources/FFMpeg" "$SOURCE_PATH"

# Catalyst-only source patch, applied to the scratch copy (the repo tree is never modified):
# see native-scripts/ffmpeg-patches/*.patch for the rationale.
PATCH_DIR="$(cd "$(dirname "$0")" && pwd)/ffmpeg-patches"
for p in "$PATCH_DIR"/*.patch; do
  (cd "$SOURCE_PATH" && patch -p1 --forward --no-backup-if-mismatch < "$p")
done

mkdir -p "$SOURCE_PATH/libvpx/include/vpx" "$SOURCE_PATH/libvpx/lib"
for x in vp8.h vp8cx.h vp8dx.h vpx_codec.h vpx_decoder.h vpx_encoder.h vpx_frame_buffer.h vpx_image.h vpx_integer.h vpx_version.h vpx_ext_ratectrl.h vpx_tpl.h; do
  cp "$NATIVE/third-party/libvpx/Public/vpx/$x" "$SOURCE_PATH/libvpx/include/vpx/"
done
cp "$NATIVE/third-party/libvpx/Public/vpx/libVPX.a" "$SOURCE_PATH/libvpx/lib/"

mkdir -p "$SOURCE_PATH/libopus/include/opus" "$SOURCE_PATH/libopus/lib"
for x in opus.h opus_defines.h opus_multistream.h opus_projection.h opus_types.h; do
  cp "$NATIVE/third-party/opus/Public/opus/$x" "$SOURCE_PATH/libopus/include/opus/"
done
cp "$NATIVE/third-party/opus/Public/opus/lib/libopus.a" "$SOURCE_PATH/libopus/lib/"

mkdir -p "$SOURCE_PATH/libdav1d/include/compat/msvc" "$SOURCE_PATH/libdav1d/include/compat/gcc" \
         "$SOURCE_PATH/libdav1d/include/common" "$SOURCE_PATH/libdav1d/include/dav1d" "$SOURCE_PATH/libdav1d/lib"
for x in compat/msvc/stdatomic.h compat/gcc/stdatomic.h compat/getopt.h common/dump.h common/frame.h common/bitdepth.h \
         common/attributes.h common/validate.h common/intops.h dav1d/picture.h dav1d/version.h dav1d/data.h \
         dav1d/headers.h dav1d/common.h dav1d/dav1d.h; do
  cp "$NATIVE/third-party/dav1d/Public/$x" "$SOURCE_PATH/libdav1d/include/$x"
done
cp "$NATIVE/third-party/dav1d/Public/dav1d/lib/libdav1d.a" "$SOURCE_PATH/libdav1d/lib/"

# ---- build-ffmpeg-bazel.sh (release, single arch "catalyst_arm64")
BUILD_DIR="$WORK/build"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"
RAW_ARCH="catalyst_arm64"
ARCH="arm64"
SOURCE="$SOURCE_PATH/ffmpeg-$FF_VERSION"
GAS_PREPROCESSOR_PATH="$SOURCE_PATH/gas-preprocessor.pl"
FAT="$BUILD_DIR/FFmpeg-iOS"
SCRATCH="$BUILD_DIR/scratch"
THIN="$BUILD_DIR/thin"
PKG_CONFIG="$SOURCE_PATH/pkg-config"
export PATH="$SOURCE_PATH:$PATH"
LIB_NAMES="libavcodec libavformat libavutil libswresample"

CONFIGURE_FLAGS="--enable-cross-compile --disable-programs \
                 --disable-armv5te --disable-armv6 --disable-armv6t2 \
                 --disable-doc --enable-pic --disable-all --disable-everything \
                 --enable-avcodec  \
                 --enable-swresample \
                 --enable-avformat \
                 --disable-xlib \
                 --enable-libopus \
                 --enable-libvpx \
                 --enable-libdav1d \
                 --enable-bsf=aac_adtstoasc,vp9_superframe,h264_mp4toannexb \
                 --enable-decoder=h264,libvpx_vp9,hevc,libopus,flac,pcm_s16le,pcm_s24le,pcm_f32le,libdav1d,av1,mp3 \
                 --enable-demuxer=aac,mov,m4v,mp3,ogg,libopus,flac,wav,aiff,matroska,mpegts, \
                 --enable-parser=aac,h264,mp3,libopus \
                 --enable-protocol=file \
                 --enable-muxer=mp4,matroska,ogg,mpegts \
                 "
# VARIANT=release
CONFIGURE_FLAGS="$CONFIGURE_FLAGS --disable-debug"

EXTRA_CFLAGS="-DCONFIG_SAFE_BITSTREAM_READER=1"
# iOS: "$EXTRA_CFLAGS -arch arm64 -mios-version-min=13.0"  ->  macabi: target triple instead of version-min
CFLAGS="$EXTRA_CFLAGS -arch $ARCH --target=$TRIPLE -isysroot $SDK_PATH"
CC="xcrun -sdk macosx clang"
AS="$GAS_PREPROCESSOR_PATH -arch aarch64 -- $CC"
EXPORT="GASPP_FIX_XCODE5=1"
LDFLAGS="$CFLAGS"

LIBOPUS_PATH="$SOURCE_PATH/libopus"
LIBVPX_PATH="$SOURCE_PATH/libvpx"
LIBDAV1D_PATH="$SOURCE_PATH/libdav1d"

mkdir -p "$SCRATCH/$RAW_ARCH" "$THIN/$RAW_ARCH"
pushd "$SCRATCH/$RAW_ARCH"
build_tmpdir="${TMPDIR:-/tmp}"
TMPDIR="${build_tmpdir%/}" "$SOURCE/configure" \
    --target-os=darwin \
    --arch=$ARCH \
    --cc="$CC" \
    --as="$AS" \
    $CONFIGURE_FLAGS \
    --enable-audiotoolbox \
    --enable-decoder=alac_at,gsm_ms_at,aac_at \
    --enable-encoder=libvpx_vp9,aac_at \
    --enable-hwaccel=h264_videotoolbox,hevc_videotoolbox,av1_videotoolbox \
    --extra-cflags="$CFLAGS" \
    --extra-ldflags="$LDFLAGS" \
    --prefix="$THIN/$RAW_ARCH" \
    --pkg-config="$PKG_CONFIG" \
    --pkg-config-flags="--libopus_path $LIBOPUS_PATH --libvpx_path $LIBVPX_PATH --libdav1d_path $LIBDAV1D_PATH"
CONFIGURE_END=$(date +%s)

# sanity: no version-min flag may leak into the generated flags
if grep -E -- '-m(ios|macosx|iphoneos)[a-z-]*version-min' ffbuild/config.mak; then
  echo "ERROR: a -m*-version-min flag leaked into config.mak"; exit 1
fi
grep -E '^(CC|AS|CFLAGS|ASFLAGS|LDFLAGS|ARCH)=' ffbuild/config.mak

make -j"$JOBS" install $EXPORT
popd
MAKE_END=$(date +%s)

# "fat" step of the script (single arch -> plain copy; lipo -create of one thin lib is a no-op)
mkdir -p "$FAT/lib"
for LIB_NAME in $LIB_NAMES; do
  lipo -create "$THIN/$RAW_ARCH/lib/$LIB_NAME.a" -output "$FAT/lib/$LIB_NAME.a"
done
cp -rf "$THIN/$RAW_ARCH/include" "$FAT"

# ---- genrule outs: Public/third_party/ffmpeg/<h>, Public/<h>, lib*.a   (header list read from BUILD)
HEADERS=$(sed -n '/^ffmpeg_header_paths = \[/,/^\]/p' "$REPO/$PKG/BUILD" | grep -o '"[^"]*"' | tr -d '"')
test "$(echo "$HEADERS" | wc -l | tr -d ' ')" = "109"
rm -rf "$OUT/Public" "$OUT"/lib*.a
for h in $HEADERS; do
  mkdir -p "$OUT/Public/third_party/ffmpeg/$(dirname "$h")" "$OUT/Public/$(dirname "$h")"
  cp "$FAT/include/$h" "$OUT/Public/third_party/ffmpeg/$h"
  cp "$FAT/include/$h" "$OUT/Public/$h"
done
for LIB_NAME in $LIB_NAMES; do
  cp "$FAT/lib/$LIB_NAME.a" "$OUT/$LIB_NAME.a"
done
END=$(date +%s)

echo "ffmpeg: configure $((CONFIGURE_END-START))s, make+install $((MAKE_END-CONFIGURE_END))s, total $((END-START))s"
echo "--- verification ---"
for LIB_NAME in $LIB_NAMES; do
  echo "== $OUT/$LIB_NAME.a"
  lipo -archs "$OUT/$LIB_NAME.a"
  otool -l "$OUT/$LIB_NAME.a" | grep -A4 LC_BUILD_VERSION | grep -E 'platform|minos' | sort -u
done
nm -g "$OUT/libavcodec.a" | grep -E ' T _(avcodec_open2|avcodec_send_packet|avcodec_receive_frame|avcodec_find_decoder|av_packet_alloc|ff_h264_decode_init_vlc|ff_hevc_decode_nal_sps)$' || true
nm -g "$OUT/libavformat.a" | grep -E ' T _(avformat_open_input|avformat_find_stream_info|av_read_frame|avformat_alloc_output_context2|avio_alloc_context)$' || true
nm -g "$OUT/libavutil.a" | grep -E ' T _(av_frame_alloc|av_malloc|av_log|av_dict_set|av_hwdevice_ctx_create)$' || true
nm -g "$OUT/libswresample.a" | grep -E ' T _(swr_alloc|swr_convert|swr_init)$' || true
# the outs are single-arch "fat" wrappers (lipo -create), like the iOS ones; thin before ar(1)
THIN_TMP="$WORK/thin-check.a"; lipo -thin arm64 "$OUT/libavcodec.a" -output "$THIN_TMP"
echo "objects in libavcodec.a: $(ar t "$THIN_TMP" | grep -c '\.o$'), NEON asm objects: $(ar t "$THIN_TMP" | grep -c '_neon\.o$')"
rm -f "$THIN_TMP"
find "$OUT/Public" -type f | wc -l
