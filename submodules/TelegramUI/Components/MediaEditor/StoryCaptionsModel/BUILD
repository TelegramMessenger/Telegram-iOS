load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Story captions' pure model: word types, phrasing and line wrapping. Foundation, CoreGraphics and CoreText only.
swift_library(
    name = "StoryCaptionsModel",
    module_name = "StoryCaptionsModel",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/MediaEditor/StoryCaptionsModel:StoryCaptionsModelTests`.
swift_test(
    name = "StoryCaptionsModelTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":StoryCaptionsModel",
    ],
)
