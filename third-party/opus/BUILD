
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_test.bzl", "cc_test")

headers = [
    "opus.h",
    "opus_defines.h",
    "opus_multistream.h",
    "opus_projection.h",
    "opus_types.h",
]

libs = [
    "opus",
]

genrule(
    name = "opus_build",
    srcs = [
        "build-opus-bazel.sh",
        "opus-1.6.1.tar.gz",
    ],
    cmd_bash = 
    """
    set -ex

    if [ "$(TARGET_CPU)" == "ios_armv7" ]; then
        BUILD_ARCH="armv7"
    elif [ "$(TARGET_CPU)" == "ios_arm64" ]; then
        BUILD_ARCH="arm64"
    elif [ "$(TARGET_CPU)" == "ios_sim_arm64" ]; then
        BUILD_ARCH="sim_arm64"
    elif [ "$(TARGET_CPU)" == "ios_x86_64" ]; then
        BUILD_ARCH="x86_64"
    elif [ "$(TARGET_CPU)" == "k8" ] || [ "$(TARGET_CPU)" == "x86_64" ]; then
        BUILD_ARCH="linux_x86_64"
    elif [ "$(TARGET_CPU)" == "aarch64" ] || [ "$(TARGET_CPU)" == "arm64" ]; then
        BUILD_ARCH="linux_arm64"
    elif [ "$(TARGET_CPU)" == "darwin_arm64" ]; then
        BUILD_ARCH="macos_arm64"
    else
        echo "Unsupported architecture $(TARGET_CPU)"
    fi

    BUILD_DIR="$(RULEDIR)/build_$${BUILD_ARCH}"
    rm -rf "$$BUILD_DIR"
    mkdir -p "$$BUILD_DIR"

    cp $(location :build-opus-bazel.sh) "$$BUILD_DIR/"
    cp $(location :opus-1.6.1.tar.gz) "$$BUILD_DIR/"

    mkdir -p "$$BUILD_DIR/Public/opus"

    sh $$BUILD_DIR/build-opus-bazel.sh $$BUILD_ARCH "$$BUILD_DIR" opus-1.6.1.tar.gz
    """ +
    "\n".join([
        "cp -f \"$$BUILD_DIR/built/include/opus/{}\" \"$(location Public/opus/{})\"".format(header, header) for header in headers
    ]) +
    "\n" +
    "\n".join([
        "cp -f \"$$BUILD_DIR/built/lib/lib{}.a\" \"$(location Public/opus/lib/lib{}.a)\"".format(lib, lib) for lib in libs
    ]),
    outs = ["Public/opus/" + x for x in headers] +
    ["Public/opus/lib/lib{}.a".format(x) for x in libs],
    visibility = [
        "//visibility:public",
    ]
)

cc_library(
    name = "opus_lib",
    srcs = [":Public/opus/lib/lib" + x + ".a" for x in libs],
)

cc_library(
    name = "opus_cc",
    hdrs = [":Public/opus/" + x for x in headers],
    includes = [
        "Public",
    ],
    deps = [
        ":opus_lib",
    ],
    visibility = [
        "//visibility:public",
    ],
)

cc_library(
    name = "opus",
    hdrs = [":Public/opus/" + x for x in headers],
    includes = [
        "Public",
    ],
    deps = [
        ":opus_lib",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# libopus is built without its neural weights (USE_WEIGHTS_FILE, build-opus-bazel.sh): DRED and the deep concealment
# load them from this blob (OPUS_SET_DNN_BLOB), which libopus's own dnn/write_lpcnet_weights.c writes from the same
# release's weight tables (1,998,208 bytes for 1.6.1: DRED, PLC, FARGAN, PitchDNN). The app downloads it as the
# server lists it in messages.getVoipModels (TelegramCallsUI OpusDredWeightsLoader, which pins its size and sha256: a new
# Opus release needs a new pin); tgcalls takes it as GroupInstanceDescriptor::opusDnnWeights (none: no DRED).
genrule(
    name = "opus_dnn_weights",
    srcs = ["opus-1.6.1.tar.gz"],
    outs = ["opus_dnn_weights.bin"],
    cmd_bash = """
    set -e
    WORK="$$(mktemp -d)"
    tar -xzf $(location :opus-1.6.1.tar.gz) -C "$$WORK"
    SRC="$$WORK/opus-1.6.1"
    cc -O1 -w -DENABLE_DRED -I"$$SRC/include" -I"$$SRC/celt" -I"$$SRC/silk" -I"$$SRC/dnn" \
        "$$SRC/dnn/write_lpcnet_weights.c" "$$SRC/dnn/parse_lpcnet_weights.c" -lm -o "$$WORK/write_weights"
    (cd "$$WORK" && ./write_weights)
    cp "$$WORK/weights_blob.bin" "$@"
    rm -rf "$$WORK"
    """,
    visibility = ["//visibility:public"],
)

# Host check that libopus carries DRED (the group-call design) and takes its weights from the blob:
# ./build-input/bazel-9.2.0-darwin-arm64 test //third-party/opus:opus_dred_smoke_test
cc_test(
    name = "opus_dred_smoke_test",
    srcs = ["tests/OpusDredSmokeTest.c"],
    args = ["$(rootpath :opus_dnn_weights)"],
    data = [":opus_dnn_weights"],
    deps = [":opus"],
)
