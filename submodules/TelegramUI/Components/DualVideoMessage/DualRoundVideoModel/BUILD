load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Video message v2: the dual round video's layout model, shapes and reactions, ported from the prototype
# (DualVideoMessages), plus the recorded layout inputs, their replay and the message metadata.
# Pure Swift (Foundation, CoreGraphics, QuartzCore, simd): the compositor while recording and the chat's clip while
# playing both run it.
swift_library(
    name = "DualRoundVideoModel",
    module_name = "DualRoundVideoModel",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test. Run with
# `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel:DualRoundVideoModelTests`.
swift_test(
    name = "DualRoundVideoModelTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":DualRoundVideoModel",
    ],
)
