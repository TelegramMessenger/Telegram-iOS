load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "AttachmentUI",
    module_name = "AttachmentUI",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/AccountContext:AccountContext",
        "//submodules/LegacyComponents:LegacyComponents",
        "//submodules/TelegramStringFormatting:TelegramStringFormatting",
        "//submodules/AppBundle:AppBundle",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/UIKitRuntimeUtils:UIKitRuntimeUtils",
        "//submodules/DirectionalPanGesture:DirectionalPanGesture",
        "//submodules/AttachmentTextInputPanelNode:AttachmentTextInputPanelNode",
        "//submodules/ChatSendMessageActionUI:ChatSendMessageActionUI",
        "//submodules/ContextUI:ContextUI",
        "//submodules/ManagedAnimationNode:ManagedAnimationNode",
        "//submodules/PhotoResources:PhotoResources",
        "//submodules/MediaResources:MediaResources",
        "//submodules/SemanticStatusNode:SemanticStatusNode",
        "//submodules/MoreButtonNode:MoreButtonNode",
        "//submodules/Components/AnimatedStickerComponent:AnimatedStickerComponent",
        "//submodules/Components/MultilineTextComponent:MultilineTextComponent",
        "//submodules/ShimmerEffect:ShimmerEffect",
        "//submodules/TextFormat:TextFormat",
        "//submodules/TelegramUI/Components/LegacyMessageInputPanel",
        "//submodules/TelegramUI/Components/LegacyMessageInputPanelInputView",
        "//submodules/ReactionSelectionNode",
        "//submodules/TelegramUI/Components/Chat/TopMessageReactions",
        "//submodules/TelegramUI/Components/MinimizedContainer",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/TelegramUI/Components/EdgeEffect",
        "//submodules/TelegramUI/Components/LiquidLens",
        "//submodules/TelegramUI/Components/TabSelectionRecognizer",
        "//submodules/TelegramBaseController",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "AttachmentUITestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":AttachmentUI",
        "//submodules/Display:Display",
    ],
)

ios_test_runner(
    name = "AttachmentUITestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "AttachmentUITests",
    minimum_os_version = "15.0",
    runner = ":AttachmentUITestRunner",
    deps = [
        ":AttachmentUITestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
