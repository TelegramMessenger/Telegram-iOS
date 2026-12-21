load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# SIM binding's frozen screen, its rules (docs/superpowers/specs/2026-12-18-sim-binding-part2-design.md): which text, when
# Hindi, when the block shows or lifts, and the bundled Hindi text. No UI, Foundation only.
swift_library(
    name = "SimBindingModel",
    module_name = "SimBindingModel",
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
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Settings/SimBindingModel:SimBindingModelTests`.
swift_test(
    name = "SimBindingModelTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":SimBindingModel",
    ],
)
