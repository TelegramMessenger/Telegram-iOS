#! /bin/sh
# Builds SVT-AV1's encoder library (static, Release, RTC build) for one architecture.
# Usage: build-svt-av1-bazel.sh <arm64|sim_arm64|macos_arm64|linux_arm64|linux_x86_64> <source dir> <build dir>

set -ex

ARCH="$1"
SOURCE_DIR=$(cd "$2"; pwd -P)
BUILD_DIR=$(echo "$(cd "$(dirname "$3")"; pwd -P)/$(basename "$3")")

# Release in every Bazel configuration: an unoptimised encoder cannot keep up in real time.
COMMON_ARGS="-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_APPS=OFF -DBUILD_TESTING=OFF -DRTC_BUILD=ON -DENABLE_SVE=OFF -DENABLE_SVE2=OFF -DSVT_AV1_LTO=OFF -DEXCLUDE_HASH=ON -DCMAKE_OUTPUT_DIRECTORY=$BUILD_DIR/out/"
# The library lands in $BUILD_DIR/out/libSvtAv1Enc.a.

write_apple_toolchain() {
  touch toolchain.cmake
  echo "set(CMAKE_SYSTEM_NAME Darwin)" >> toolchain.cmake
  echo "set(CMAKE_SYSTEM_PROCESSOR aarch64)" >> toolchain.cmake
  echo "set(CMAKE_C_COMPILER $(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang)" >> toolchain.cmake
  echo "set(CMAKE_CXX_COMPILER $(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang++)" >> toolchain.cmake
}

mkdir -p "$BUILD_DIR/build"
cd "$BUILD_DIR/build"

if [ "$ARCH" = "arm64" ]; then
  PLATFORMDIR="$(xcode-select -p)/Platforms/iPhoneOS.platform"
  SYSROOT=$(ls -d $PLATFORMDIR/Developer/SDKs/iPhoneOS*.sdk | head -1)
  export CFLAGS="-arch arm64 -miphoneos-version-min=13.0 -funwind-tables"
  export CXXFLAGS="$CFLAGS"
  # The NEON .S files are CMake's ASM language, which reads ASMFLAGS: without it they carry the SDK's own minimum OS.
  export ASMFLAGS="$CFLAGS"
  write_apple_toolchain
  cmake -G"Unix Makefiles" -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake -DCMAKE_OSX_SYSROOT="$SYSROOT" -DCMAKE_OSX_ARCHITECTURES=arm64 $COMMON_ARGS "$SOURCE_DIR"
  JOBS=$(/usr/sbin/sysctl -n hw.ncpu)
elif [ "$ARCH" = "sim_arm64" ]; then
  PLATFORMDIR="$(xcode-select -p)/Platforms/iPhoneSimulator.platform"
  SYSROOT=$(ls -d $PLATFORMDIR/Developer/SDKs/iPhoneSimulator*.sdk | head -1)
  export CFLAGS="-arch arm64 --target=arm64-apple-ios13.0-simulator -miphonesimulator-version-min=13.0 -funwind-tables"
  export CXXFLAGS="$CFLAGS"
  export ASMFLAGS="$CFLAGS"
  write_apple_toolchain
  cmake -G"Unix Makefiles" -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake -DCMAKE_OSX_SYSROOT="$SYSROOT" -DCMAKE_OSX_ARCHITECTURES=arm64 $COMMON_ARGS "$SOURCE_DIR"
  JOBS=$(/usr/sbin/sysctl -n hw.ncpu)
elif [ "$ARCH" = "macos_arm64" ]; then
  PLATFORMDIR="$(xcode-select -p)/Platforms/MacOSX.platform"
  SYSROOT=$(ls -d $PLATFORMDIR/Developer/SDKs/MacOSX*.sdk | head -1)
  export CFLAGS="-arch arm64 --target=arm64-apple-macosx14.0 -mmacosx-version-min=14.0 -funwind-tables"
  export CXXFLAGS="$CFLAGS"
  export ASMFLAGS="$CFLAGS"
  write_apple_toolchain
  cmake -G"Unix Makefiles" -DCMAKE_TOOLCHAIN_FILE=toolchain.cmake -DCMAKE_OSX_SYSROOT="$SYSROOT" -DCMAKE_OSX_ARCHITECTURES=arm64 $COMMON_ARGS "$SOURCE_DIR"
  JOBS=$(/usr/sbin/sysctl -n hw.ncpu)
elif [ "$ARCH" = "linux_arm64" ] || [ "$ARCH" = "linux_x86_64" ]; then
  # Native Linux build with the system cmake, as dav1d's uses the system meson.
  cmake -G"Unix Makefiles" -DCMAKE_POSITION_INDEPENDENT_CODE=ON $COMMON_ARGS "$SOURCE_DIR"
  JOBS=$(nproc)
else
  echo "Unsupported architecture $ARCH"
  exit 1
fi

cmake --build . --target SvtAv1Enc -j "$JOBS"
