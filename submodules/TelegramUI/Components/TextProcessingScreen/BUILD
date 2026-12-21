load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "TextProcessingScreen",
    module_name = "TextProcessingScreen",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display",
        "//submodules/TelegramPresentationData",
        "//submodules/ComponentFlow",
        "//submodules/Components/ViewControllerComponent",
        "//submodules/Components/ComponentDisplayAdapters",
        "//submodules/AccountContext",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/TelegramUI/Components/ButtonComponent",
        "//submodules/Components/BundleIconComponent",
        "//submodules/TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/PresentationDataUtils",
        "//submodules/Components/ResizableSheetComponent",
        "//submodules/TelegramUI/Components/GlassBarButtonComponent",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/TelegramUI/Components/TabBarComponent",
        "//submodules/TranslateUI",
        "//submodules/TextFormat",
        "//submodules/TelegramUI/Components/PlainButtonComponent",
        "//submodules/TelegramUI/Components/CheckComponent",
        "//submodules/ShimmerEffect",
        "//submodules/TelegramUI/Components/LottieComponent",
        "//submodules/TelegramUI/Components/ListSectionComponent",
        "//submodules/TelegramUI/Components/ListActionItemComponent",
        "//submodules/TelegramUI/Components/TooltipComponent",
        "//submodules/TelegramUI/Components/ToastComponent",
        "//submodules/TelegramUI/Components/InteractiveTextComponent",
        "//submodules/TelegramUI/Components/EmojiStatusComponent",
        "//submodules/TelegramUI/Components/ListMultilineTextFieldItemComponent",
        "//submodules/TelegramUI/Components/TextFieldComponent",
        "//submodules/TelegramUI/Components/EntityKeyboard",
        "//submodules/TelegramNotices",
        "//submodules/Markdown",
        "//submodules/TelegramUIPreferences",
        "//submodules/ChatSendMessageActionUI",
        "//submodules/TextSelectionNode",
        "//submodules/Pasteboard",
        "//submodules/Speak",
        "//submodules/ContextUI",
        "//submodules/InstantPageUI",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "TextProcessingScreenTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":TextProcessingScreen",
        "//submodules/Display",
    ],
)

ios_test_runner(
    name = "TextProcessingScreenTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "TextProcessingScreenTests",
    minimum_os_version = "15.0",
    runner = ":TextProcessingScreenTestRunner",
    deps = [
        ":TextProcessingScreenTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
