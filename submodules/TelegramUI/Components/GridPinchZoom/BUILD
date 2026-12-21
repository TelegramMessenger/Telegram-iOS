load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "GridPinchZoom",
    module_name = "GridPinchZoom",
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

# Host (macOS) test: the module needs nothing but CoreGraphics and QuartzCore.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/GridPinchZoom:GridPinchZoomTests`.
swift_test(
    name = "GridPinchZoomTests",
    srcs = [
        "Tests/GridPinchZoomTests.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":GridPinchZoom",
    ],
)
