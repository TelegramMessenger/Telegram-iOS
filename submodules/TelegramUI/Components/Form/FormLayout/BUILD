load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# The form screen's pure rules (docs/superpowers/specs/2026-12-18-componentflow-form-screens-design.md): the spacing
# between headers, cards and footers, each row's position in its card, the width cap, grouping entries into sections.
# No UI: Foundation and CoreGraphics only, so it builds and tests on the Mac host.
swift_library(
    name = "FormLayout",
    module_name = "FormLayout",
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
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Form/FormLayout:FormLayoutTests`.
swift_test(
    name = "FormLayoutTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":FormLayout",
    ],
)
