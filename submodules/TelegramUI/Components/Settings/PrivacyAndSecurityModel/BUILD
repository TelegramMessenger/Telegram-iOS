load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Privacy and Security's rows (docs/superpowers/specs/2026-12-18-componentflow-form-screens-design.md, the pilot): no UI,
# Foundation only.
swift_library(
    name = "PrivacyAndSecurityModel",
    module_name = "PrivacyAndSecurityModel",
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
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Settings/PrivacyAndSecurityModel:PrivacyAndSecurityModelTests`.
swift_test(
    name = "PrivacyAndSecurityModelTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":PrivacyAndSecurityModel",
    ],
)
