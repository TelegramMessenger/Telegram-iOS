load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# The Settings tab's pure rules (docs/superpowers/specs/2026-11-20-settings-v2-design.md, Settings v2): no UI,
# Foundation only.
swift_library(
    name = "SettingsModel",
    module_name = "SettingsModel",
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

# Host (macOS) test: the module needs nothing but Foundation.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Settings/SettingsModel:SettingsModelTests`.
swift_test(
    name = "SettingsModelTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":SettingsModel",
    ],
)
