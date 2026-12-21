load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "ChatInputMessageAccessoryPanel",
    module_name = "ChatInputMessageAccessoryPanel",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramPresentationData",
        "//submodules/ComponentFlow",
        "//submodules/AccountContext",
        "//submodules/TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramUI/Components/Chat/ChatInputAccessoryPanel",
        "//submodules/Display",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/Components/MultilineTextWithEntitiesComponent",
        "//submodules/TelegramStringFormatting",
        "//submodules/PhotoResources",
        "//submodules/TextFormat",
        "//submodules/TelegramUI/Components/CompositeTextNode",
        "//submodules/ChatInterfaceState",
        "//submodules/TelegramNotices",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoMessageData",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "ChatInputMessageAccessoryPanelTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":ChatInputMessageAccessoryPanel",
        "//submodules/TelegramCore",
    ],
)

# The runner MUST pin a real device/OS: the default runner picks an invalid
# device and the test process exits 15.
ios_test_runner(
    name = "ChatInputMessageAccessoryPanelTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ChatInputMessageAccessoryPanelTests",
    minimum_os_version = "15.0",
    runner = ":ChatInputMessageAccessoryPanelTestRunner",
    deps = [
        ":ChatInputMessageAccessoryPanelTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
