load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# SIM binding's frozen screen (docs/superpowers/specs/2026-12-18-sim-binding-part2-design.md, section B): the block that
# covers the app while the server keeps the session restricted; and Part 3's SIM Verification screen
# (docs/superpowers/specs/2026-12-20-sim-binding-part3-design.md, H). Its rules and Hindi text are in `SimBindingModel`.
swift_library(
    name = "SimBindingScreen",
    module_name = "SimBindingScreen",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display",
        "//submodules/TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/ComponentFlow",
        "//submodules/Components/ViewControllerComponent",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/Components/BalancedTextComponent",
        "//submodules/TelegramUI/Components/ButtonComponent",
        "//submodules/TelegramPresentationData",
        "//submodules/PresentationDataUtils",
        "//submodules/AccountContext",
        "//submodules/ActionSheetPeerItem",
        "//submodules/LocalizedPeerData",
        "//submodules/PhoneNumberFormat",
        "//submodules/SettingsUI",
        "//submodules/TelegramUI/Components/Settings/SimBindingModel",
        "//submodules/TelegramUI/Components/Settings/SimBindingCore",
        "//submodules/SimBindRules",
        "//submodules/Components/SheetComponent",
        "//submodules/AuthorizationUI",
        "//submodules/UndoUI",
        "//submodules/TelegramUI/Components/ListSectionComponent",
        "//submodules/TelegramUI/Components/ListActionItemComponent",
    ],
    visibility = [
        "//visibility:public",
    ],
)
