load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "WalletUsernameAddressScreen",
    module_name = "WalletUsernameAddressScreen",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/AccountContext",
        "//submodules/ComponentFlow",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/Components/ViewControllerComponent",
        "//submodules/Display",
        "//submodules/PresentationDataUtils",
        "//submodules/SearchBarNode",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/TelegramPresentationData",
        "//submodules/TelegramStringFormatting",
        "//submodules/WalletContext",
        "//submodules/UndoUI",
        "//submodules/TelegramUI/Components/AlertComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertTransferHeaderComponent",
        "//submodules/TelegramUI/Components/AvatarComponent",
        "//submodules/TelegramUI/Components/ChatListHeaderComponent",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/TelegramUI/Components/NavigationBarComponent",
        "//submodules/TelegramUI/Components/SideColumnLayout",
        "//submodules/TelegramUI/Components/Wallet/WalletUsernameCollectibleComponent",
        "//submodules/TelegramUI/Components/Wallet/WalletTransactionItemComponent",
    ],
    visibility = [
        "//visibility:public",
    ],
)
