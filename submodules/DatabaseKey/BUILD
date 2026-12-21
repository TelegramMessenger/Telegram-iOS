load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "DatabaseKey",
    module_name = "DatabaseKey",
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

# Host (macOS) test: the rules need nothing but Foundation.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/DatabaseKey:DatabaseKeyTests`.
swift_test(
    name = "DatabaseKeyTests",
    srcs = glob([
        "Tests/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":DatabaseKey",
    ],
)
