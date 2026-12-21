load("@build_bazel_rules_swift//swift:swift.bzl", "swift_binary", "swift_library", "swift_test")
load(
    "@build_bazel_rules_apple//apple:resources.bzl",
    "apple_metal_library",
    "apple_resource_bundle",
)
load(
    "//build-system/bazel-utils:plist_fragment.bzl",
    "plist_fragment",
)

# tinyasr's full-context encoder on the GPU (Metal 4) for whole-file passes: the shaders, the `.tzf` weight reader and
# (later) the encoder tinyasr calls for a file (`TinyASRHostEncoder`). Foundation + Metal only. Design:
# docs/superpowers/specs/2026-12-02-tinyasr-gpu-encoder-integration-design.md. Its host tests run on the Mac's GPU:
# `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationGPU:ChatInputDictationGPUTests`.

# The shaders, compiled for Metal 4 (matmul2d needs it): the rule's own target triple is the build's deployment
# minimum, which refuses `-std=metal4.0`, so a later `-target` raises it to 26 (the compiler takes the last one).
apple_metal_library(
    name = "TinyASRGPUShaders",
    srcs = [
        "Metal/encoder.metal",
        "Metal/encoder_mpp.metal",
        "Metal/tinylid.metal",
    ],
    out = "TinyASRGPU.metallib",
    copts = [
        "-std=metal4.0",
        "-O2",
    ] + select({
        "//build-system:ios_sim_arm64": ["-target", "air64-apple-ios26.0-simulator"],
        "@platforms//os:macos": ["-target", "air64-apple-macosx26.0"],
        "//conditions:default": ["-target", "air64-apple-ios26.0"],
    }),
)

plist_fragment(
    name = "ChatInputDictationGPUShadersInfoPlist",
    extension = "plist",
    template =
    """
    <key>CFBundleIdentifier</key>
    <string>org.telegram.ChatInputDictationGPUShaders</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleName</key>
    <string>ChatInputDictationGPUShaders</string>
    """
)

# The app's copy of the library: `TinyASRGPUSupport.libraryURL(in:)` finds it in this bundle.
apple_resource_bundle(
    name = "ChatInputDictationGPUShaders",
    infoplists = [
        ":ChatInputDictationGPUShadersInfoPlist",
    ],
    resources = [
        ":TinyASRGPUShaders",
    ],
    visibility = ["//visibility:public"],
)

# The encoder runs per-element loops on the CPU too (the reader's dequantization, the position tables): `-O` here as
# in GradientBackground and AnimatedStickerNode (root CLAUDE.md, "Per-module `-O`").
swift_library(
    name = "ChatInputDictationGPU",
    module_name = "ChatInputDictationGPU",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-O",
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngine",
    ],
    visibility = [
        "//visibility:public",
    ],
)

_TEST_SUPPORT = glob([
    "Tests/Support/*.swift",
]) + [
    # the engine tests' resources (the models unzipped once a run, the clips), shared rather than copied
    "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:Tests/TestResources.swift",
]

_TEST_DATA = [
    ":TinyASRGPUShaders",
    "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:clips",
    "//third-party/tinyasr:models",
    "//third-party/tinylid:model",
]

_TEST_DEPS = [
    ":ChatInputDictationGPU",
    "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngine",
]

# The shaders, the reader and the encoder in file passes against the app's CPU path (tinyasr's int8 kernels).
swift_test(
    name = "ChatInputDictationGPUTests",
    # Alone: it times a build against a 0.5 s delay and runs every pack through tinyasr and the GPU.
    tags = ["exclusive"],
    srcs = glob([
        "Tests/*.swift",
    ]) + _TEST_SUPPORT,
    copts = [
        "-warnings-as-errors",
    ],
    data = _TEST_DATA,
    deps = _TEST_DEPS,
)

# The encoder's frames against tinyasr's own encoder on its float kernel, which tinyasr picks once a process: a target
# of its own.
swift_test(
    name = "ChatInputDictationGPUFloatTests",
    tags = ["exclusive"],
    srcs = glob([
        "Tests/Float/*.swift",
    ]) + _TEST_SUPPORT,
    copts = [
        "-warnings-as-errors",
    ],
    env = {
        "TINYASR_KERNEL": "f32",
    },
    data = _TEST_DATA,
    deps = _TEST_DEPS,
)

# Measuring only: a voice message's transcription as the app runs it, timed stage by stage, for a Mac with a phone's
# chip reached over SSH (the MacBook Neo's A18 Pro). Build with `-c opt --macos_minimum_os=26.0`; usage in its source.
swift_binary(
    name = "SpeechBenchmark",
    module_name = "SpeechBenchmark",
    srcs = ["Benchmark/main.swift"],
    deps = [
        ":ChatInputDictationGPU",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngine",
        "//submodules/OpusBinding",
    ],
)
