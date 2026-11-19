#!/bin/sh
# Generates the video decoder test's fixtures: one-second mp4 slices, one GOP each, of every codec the vendored FFmpeg
# decodes (H.264, HEVC, VP9, AV1), as a broadcast video part carries them behind its header.
# Needs ffmpeg with libx264, libx265, libvpx-vp9 and libsvtav1 (Homebrew's has them). The generated files are committed;
# builds never run this.
# Usage: make-video-fixtures.sh <output directory>
set -e
out="${1:-.}"

encode() {
    name="$1"; size="$2"; shift 2
    ffmpeg -hide_banner -loglevel error -y \
        -f lavfi -i "testsrc2=size=${size}:rate=30" -frames:v 30 -pix_fmt yuv420p \
        "$@" -g 30 -keyint_min 30 -movflags +faststart -an "${out}/${name}.mp4"
}

encode h264 320x180 -c:v libx264 -profile:v baseline -b:v 300k
encode h264_360 640x360 -c:v libx264 -profile:v baseline -b:v 600k
encode hevc 320x180 -c:v libx265 -tag:v hvc1 -b:v 300k -x265-params log-level=error
encode vp9 320x180 -c:v libvpx-vp9 -b:v 300k
encode av1 320x180 -c:v libsvtav1 -b:v 300k
# MPEG-4 Part 2: a codec the vendored FFmpeg has no decoder for, to make a codec setup fail.
encode mpeg4 320x180 -c:v mpeg4 -b:v 300k
