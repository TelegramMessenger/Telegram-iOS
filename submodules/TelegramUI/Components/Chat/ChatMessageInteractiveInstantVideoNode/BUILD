load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "ChatMessageInteractiveInstantVideoNode",
    module_name = "ChatMessageInteractiveInstantVideoNode",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
        #"-Xfrontend", "-debug-time-function-bodies"
    ],
    deps = [
        "//submodules/AsyncDisplayKit",
        "//submodules/Display",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/TelegramPresentationData",
        "//submodules/AccountContext",
        "//submodules/RadialStatusNode",
        "//submodules/SemanticStatusNode",
        "//submodules/PhotoResources",
        "//submodules/TelegramUniversalVideoContent",
        "//submodules/FileMediaResourceStatus",
        "//submodules/Components/HierarchyTrackingLayer",
        "//submodules/ComponentFlow",
        "//submodules/TelegramUI/Components/StaticGlassBackground",
        "//submodules/TelegramUI/Components/AudioTranscriptionButtonComponent",
        "//submodules/UndoUI",
        "//submodules/TelegramNotices",
        "//submodules/Markdown",
        "//submodules/TextFormat",
        "//submodules/InvisibleInkDustNode",
        "//submodules/TelegramUI/Components/Chat/ChatMessageForwardInfoNode",
        "//submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode",
        "//submodules/TelegramUI/Components/Chat/ChatMessageItemCommon",
        "//submodules/TelegramUI/Components/Chat/ChatMessageBubbleContentNode",
        "//submodules/TelegramUI/Components/Chat/ChatMessageReplyInfoNode",
        "//submodules/TelegramUI/Components/Chat/InstantVideoRadialStatusNode",
        "//submodules/TelegramUI/Components/Chat/ChatInstantVideoMessageDurationNode",
        "//submodules/TelegramUI/Components/ChatControllerInteraction",
        "//submodules/TelegramUI/Components/Chat/ChatMessageLocalTranscription",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoFile",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoPlayback",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoMessageData",
        "//submodules/MediaResources",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "ChatMessageInteractiveInstantVideoNodeTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":ChatMessageInteractiveInstantVideoNode",
        "//submodules/AsyncDisplayKit",
        "//submodules/Display",
        "//submodules/TelegramUI/Components/Chat/InstantVideoRadialStatusNode",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/TelegramUniversalVideoContent",
        "//submodules/UIKitRuntimeUtils",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoPlayback",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoMessageData",
        "//submodules/MediaResources",
    ],
)

ios_test_runner(
    name = "ChatMessageInteractiveInstantVideoNodeTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ChatMessageInteractiveInstantVideoNodeTests",
    minimum_os_version = "15.0",
    runner = ":ChatMessageInteractiveInstantVideoNodeTestRunner",
    deps = [
        ":ChatMessageInteractiveInstantVideoNodeTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
