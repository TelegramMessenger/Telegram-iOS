load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# SIM binding's decision rules (docs/superpowers/specs/2026-12-20-sim-binding-part3-design.md, section B): the iOS
# check's report, sequence numbers, due tokens, when a routine report goes, which action a screen offers, the sheet and
# the notice, the server's errors, and Part 4's diagnostics queue
# (docs/superpowers/specs/2026-12-20-sim-binding-part4-diagnostics-design.md). Foundation only; TelegramCore and the
# app both use it.
swift_library(
    name = "SimBindRules",
    module_name = "SimBindRules",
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
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/SimBindRules:SimBindRulesTests`.
swift_test(
    name = "SimBindRulesTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":SimBindRules",
    ],
)
