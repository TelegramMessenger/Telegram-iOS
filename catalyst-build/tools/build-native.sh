#!/bin/bash
# Build the arm64 Mac Catalyst archives from this checkout's pinned source.
# Optional arguments are individual library names (FFmpeg needs opus, dav1d and libvpx).
set -euo pipefail
export REPO="$(cd "$(dirname "$0")/../.." && pwd)"
export JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"
export CARGO_BUILD_JOBS="$JOBS"
libraries=(opus dav1d libvpx ffmpeg webp mozjpeg svt-av1 libjxl td mtproto-engine tlottie tinyasr tinylid wallet-engine)
if [ "$#" -eq 0 ]; then set -- "${libraries[@]}"; fi
log_dir="$REPO/catalyst-build/logs/native"
mkdir -p "$log_dir"
for library in "$@"; do
    case " ${libraries[*]} " in
        *" $library "*) ;;
        *) echo "Unknown native library: $library" >&2; exit 1 ;;
    esac
    echo "Building $library for Mac Catalyst"
    bash "$REPO/catalyst-build/native-scripts/$library.sh" 2>&1 | tee "$log_dir/$library.log"
done
