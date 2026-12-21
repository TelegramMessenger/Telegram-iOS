load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# SIM binding Part 3's app core (docs/superpowers/specs/2026-12-20-sim-binding-part3-design.md, A, F, I, N, O): the iOS
# check (CoreTelephony, iOS 27) behind TelegramCore's `SimStatusChecking`, what this device can do, the texts in English
# or Hindi, the SMS composer for the flows, and the chat list's notice. Its rules are in `SimBindRules` and
# `SimBindingModel`.
swift_library(
    name = "SimBindingCore",
    module_name = "SimBindingCore",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/Display",
        "//submodules/TelegramCore",
        "//submodules/SimBindRules",
        "//submodules/TelegramUI/Components/Settings/SimBindingModel",
        "//submodules/AccountContext",
        "//submodules/TelegramNotices",
        "//submodules/TelegramPresentationData",
        "//submodules/ComponentFlow",
        "//submodules/TelegramUI/Components/AlertComponent",
    ],
    visibility = [
        "//visibility:public",
    ],
)
