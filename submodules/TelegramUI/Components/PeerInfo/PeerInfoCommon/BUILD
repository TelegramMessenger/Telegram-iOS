load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "PeerInfoCommon",
    module_name = "PeerInfoCommon",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/AccountContext",
        "//submodules/AnimatedStickerNode",
        "//submodules/AppBundle",
        "//submodules/AsyncDisplayKit",
        "//submodules/AvatarNode",
        "//submodules/ChatListUI",
        "//submodules/ConfettiEffect",
        "//submodules/ContextUI",
        "//submodules/Display",
        "//submodules/InviteLinksUI",
        "//submodules/PresentationDataUtils",
        "//submodules/TelegramUI/Components/SendInviteLinkScreen",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramAnimatedStickerNode",
        "//submodules/TelegramCore",
        "//submodules/TelegramPresentationData",
        "//submodules/TelegramStringFormatting",
        "//submodules/UndoUI",
    ],
    visibility = [
        "//visibility:public",
    ],
)
