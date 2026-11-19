load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_test.bzl", "cc_test")

# SVT-AV1 v4.2.0 at 9292ec8e32bce26f781f277ec8739b53426c4300 (https://gitlab.com/AOMediaCodec/SVT-AV1), the parts the
# encoder library build needs. Built with its own CMake (static, Release in every configuration, RTC build).

headers = [
    "EbConfigMacros.h",
    "EbDebugMacros.h",
    "EbSvtAv1.h",
    "EbSvtAv1Enc.h",
    "EbSvtAv1ErrorCodes.h",
    "EbSvtAv1Formats.h",
    "EbSvtAv1Metadata.h",
]

filegroup(
    name = "svt_av1_sources",
    srcs = glob([
        "SVT-AV1/**/*",
    ]),
)

genrule(
    name = "svt_av1_build",
    srcs = [
        "build-svt-av1-bazel.sh",
        ":svt_av1_sources",
        "@cmake_tar_gz//file",
    ],
    cmd_bash =
    """
    set -ex

    if [ "$(TARGET_CPU)" == "ios_arm64" ]; then
        BUILD_ARCH="arm64"
    elif [ "$(TARGET_CPU)" == "ios_sim_arm64" ]; then
        BUILD_ARCH="sim_arm64"
    elif [ "$(TARGET_CPU)" == "darwin_arm64" ]; then
        BUILD_ARCH="macos_arm64"
    elif [ "$(TARGET_CPU)" == "k8" ] || [ "$(TARGET_CPU)" == "x86_64" ]; then
        BUILD_ARCH="linux_x86_64"
    elif [ "$(TARGET_CPU)" == "aarch64" ] || [ "$(TARGET_CPU)" == "arm64" ]; then
        BUILD_ARCH="linux_arm64"
    else
        echo "Unsupported architecture $(TARGET_CPU)"
        exit 1
    fi

    BUILD_DIR="$(RULEDIR)/build_$${BUILD_ARCH}"
    rm -rf "$$BUILD_DIR"
    mkdir -p "$$BUILD_DIR"

    cp $(location :build-svt-av1-bazel.sh) "$$BUILD_DIR/"
    cp -R "third-party/svt-av1/SVT-AV1" "$$BUILD_DIR/"

    if [ "$${BUILD_ARCH}" = "linux_x86_64" ] || [ "$${BUILD_ARCH}" = "linux_arm64" ]; then
        sh $$BUILD_DIR/build-svt-av1-bazel.sh $$BUILD_ARCH "$$BUILD_DIR/SVT-AV1" "$$BUILD_DIR"
    else
        CMAKE_DIR="$$(pwd)/$$BUILD_DIR/cmake"
        mkdir -p "$$CMAKE_DIR"
        tar -xzf "$(location @cmake_tar_gz//file)" -C "$$CMAKE_DIR"
        PATH="$$CMAKE_DIR/cmake-4.1.2-macos-universal/CMake.app/Contents/bin:$$PATH" sh $$BUILD_DIR/build-svt-av1-bazel.sh $$BUILD_ARCH "$$BUILD_DIR/SVT-AV1" "$$BUILD_DIR"
    fi
    """ +
    "\n".join([
        "cp -f \"$$BUILD_DIR/SVT-AV1/Source/API/{}\" \"$(location Public/svt-av1/{})\"".format(header, header) for header in headers
    ]) +
    "\n" +
    "cp -f \"$$BUILD_DIR/out/libSvtAv1Enc.a\" \"$(location Public/svt-av1/lib/libSvtAv1Enc.a)\"",
    outs = ["Public/svt-av1/" + x for x in headers] + ["Public/svt-av1/lib/libSvtAv1Enc.a"],
    visibility = [
        "//visibility:public",
    ],
)

cc_library(
    name = "svt_av1_lib",
    srcs = [":Public/svt-av1/lib/libSvtAv1Enc.a"],
)

cc_library(
    name = "svt_av1",
    hdrs = [":Public/svt-av1/" + x for x in headers],
    includes = [
        "Public",
    ],
    linkopts = select({
        "@platforms//os:linux": ["-lpthread", "-lm"],
        "//conditions:default": [],
    }),
    deps = [
        ":svt_av1_lib",
    ],
    visibility = [
        "//visibility:public",
    ],
)

cc_test(
    name = "svt_av1_api_test",
    srcs = ["tests/SvtAv1ApiTest.cpp"],
    copts = [
        "-std=c++17",
        "-DNDEBUG",
    ],
    deps = [":svt_av1"],
)
