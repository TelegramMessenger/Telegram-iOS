load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Video message v2: the dual round video's file. The two cameras sit side by side in one 848×848 frame; a timed
# metadata track (the side track) says which camera is on the left (the layout is in the message's derived data). This
# module writes the side track, reads it and the frame times back in movie time, and finishes a file (trimmed, or parts
# joined) with a pass-through export.
# Platform-neutral (AVFoundation only), so its test runs on the Mac.
swift_library(
    name = "DualRoundVideoFile",
    module_name = "DualRoundVideoFile",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    # The Mac host builds at the SDK's macOS 27, where AVAssetWriter's input and adaptor API is deprecated; the app
    # (iOS 15+) builds it with no warning. Deprecations stay warnings here, every other warning is an error.
    copts = [
        "-warnings-as-errors",
        "-Wwarning",
        "DeprecatedDeclaration",
    ],
    deps = [
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test. Run with
# `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoFile:DualRoundVideoFileTests`.
swift_test(
    name = "DualRoundVideoFileTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    # The Mac host builds at the SDK's macOS 27, where AVAssetWriter's input and adaptor API is deprecated; the app
    # (iOS 15+) builds it with no warning. Deprecations stay warnings here, every other warning is an error.
    copts = [
        "-warnings-as-errors",
        "-Wwarning",
        "DeprecatedDeclaration",
    ],
    deps = [
        ":DualRoundVideoFile",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
    ],
)
