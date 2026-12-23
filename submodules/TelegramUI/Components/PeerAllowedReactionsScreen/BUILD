load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "PeerAllowedReactionsScreen",
    module_name = "PeerAllowedReactionsScreen",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/ComponentFlow",
        "//submodules/Components/ComponentDisplayAdapters",
        "//submodules/AppBundle",
        "//submodules/Components/ViewControllerComponent",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/AccountContext",
        "//submodules/TelegramUI/Components/EntityKeyboard",
        "//submodules/TelegramUI/Components/SwitchComponent",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/Markdown",
        "//submodules/TelegramUI/Components/ButtonComponent",
        "//submodules/TelegramUI/Components/AnimatedTextComponent",
        "//submodules/TelegramUI/Components/PremiumLockButtonSubtitleComponent",
        "//submodules/Components/BundleIconComponent",
        "//submodules/Components/PagerComponent",
        "//submodules/PremiumUI",
        "//submodules/UndoUI",
        "//submodules/TextFormat",
        "//submodules/Components/HierarchyTrackingLayer",
        "//submodules/TelegramUI/Components/ListSectionComponent",
        "//submodules/TelegramUI/Components/ListItemSliderSelectorComponent",
        "//submodules/TelegramUI/Components/ListSwitchItemComponent",
        "//submodules/TextSelectionNode:TextSelectionNode",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "PeerAllowedReactionsScreenTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":PeerAllowedReactionsScreen",
    ],
)

ios_test_runner(
    name = "PeerAllowedReactionsScreenTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "PeerAllowedReactionsScreenTests",
    minimum_os_version = "15.0",
    runner = ":PeerAllowedReactionsScreenTestRunner",
    deps = [
        ":PeerAllowedReactionsScreenTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
