load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "StreamingTextReveal",
    module_name = "StreamingTextReveal",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test: the module needs nothing but Foundation.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/StreamingTextReveal:StreamingTextRevealTests`.
swift_test(
    name = "StreamingTextRevealTests",
    srcs = [
        "Tests/TextRevealControllerTests.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":StreamingTextReveal",
    ],
)
