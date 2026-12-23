load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "MosaicLayout",
    module_name = "MosaicLayout",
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

# Host (macOS) test: the module needs nothing but CoreGraphics.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/MosaicLayout:MosaicLayoutTests`.
swift_test(
    name = "MosaicLayoutTests",
    srcs = [
        "Tests/MosaicLayoutTests.swift",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":MosaicLayout",
    ],
)
