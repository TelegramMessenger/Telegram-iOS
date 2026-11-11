load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Host (macOS) tests of the embedded watch app's message model (Telegram/WatchApp, a vendored snapshot of tgwatch,
# which carries no test target of its own). The watch app is built by xcodebuild; these compile the same sources
# for macOS. Run with `./build-input/bazel-9.2.0-darwin-arm64 test //Tests/WatchAppModel:WatchAppModelTests`.

# TDShim's generated TDLib types, under the module name the app imports.
swift_library(
    name = "TDShim",
    module_name = "TDShim",
    srcs = ["//Telegram/WatchApp:TDShimModelSources"],
    copts = ["-swift-version", "5"],
)

swift_test(
    name = "WatchAppModelTests",
    srcs = [
        "//Telegram/WatchApp:MessageModelSources",
        "Tests/SelfDestructingMediaTests.swift",
    ],
    copts = ["-swift-version", "5"],
    deps = [":TDShim"],
)
