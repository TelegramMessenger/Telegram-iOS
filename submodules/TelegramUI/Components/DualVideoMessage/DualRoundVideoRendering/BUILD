load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Video message v2: the dual round video's frame, drawn from the cameras' pictures and a layout — the compositor, the
# glass disc and the sticker flip (Core Image and Metal), ported from the prototype (DualVideoMessages).
# Platform-neutral, so its test runs on the Mac's GPU: an iOS test process here has no Metal device
# (MTLCreateSystemDefaultDevice() is nil there, and Core Image's fallback renders nothing).
swift_library(
    name = "DualRoundVideoRendering",
    module_name = "DualRoundVideoRendering",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test, on the Mac's GPU. Run with
# `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoRendering:DualRoundVideoRenderingTests`.
swift_test(
    name = "DualRoundVideoRenderingTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":DualRoundVideoRendering",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
    ],
)
