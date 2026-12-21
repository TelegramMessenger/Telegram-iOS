load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "ChatMessageInteractiveFileNode",
    module_name = "ChatMessageInteractiveFileNode",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/AsyncDisplayKit",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/Display",
        "//submodules/TelegramCore",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/TelegramPresentationData",
        "//submodules/AccountContext",
        "//submodules/PhotoResources",
        "//submodules/TelegramStringFormatting",
        "//submodules/SemanticStatusNode",
        "//submodules/FileMediaResourceStatus",
        "//submodules/CheckNode",
        "//submodules/MusicAlbumArtResources",
        "//submodules/AudioBlob",
        "//submodules/ContextUI",
        "//submodules/ChatPresentationInterfaceState",
        "//submodules/ComponentFlow",
        "//submodules/TelegramUI/Components/AudioTranscriptionButtonComponent",
        "//submodules/Components/LottieAnimationComponent",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/TelegramUI/Components/AudioWaveformComponent",
        "//submodules/ShimmerEffect",
        "//submodules/Media/ConvertOpusToAAC",
        "//submodules/Media/LocalAudioTranscription",
        "//submodules/TelegramUI/Components/Chat/ChatMessageLocalTranscription",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictation",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine",
        "//submodules/TextSelectionNode",
        "//submodules/TelegramUI/Components/AudioTranscriptionPendingIndicatorComponent",
        "//submodules/UndoUI",
        "//submodules/TelegramNotices",
        "//submodules/TelegramUI/Components/ChatControllerInteraction",
        "//submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode",
        "//submodules/TelegramUI/Components/Chat/ChatHistoryEntry",
        "//submodules/TelegramUI/Components/Chat/ChatMessageItemCommon",
        "//submodules/TelegramUI/Components/Chat/ShimmeringLinkNode",
        "//submodules/AnimatedCountLabelNode",
        "//submodules/AudioWaveform",
        "//submodules/DeviceProximity",
        "//submodules/TelegramUI/Components/StaticGlassBackground",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "ChatMessageInteractiveFileNodeTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":ChatMessageInteractiveFileNode",
        "//submodules/TelegramCore",
        "//submodules/TelegramUI/Components/Chat/ChatMessageLocalTranscription",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictation",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine",
    ],
)

ios_test_runner(
    name = "ChatMessageInteractiveFileNodeTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ChatMessageInteractiveFileNodeTests",
    minimum_os_version = "15.0",
    runner = ":ChatMessageInteractiveFileNodeTestRunner",
    deps = [
        ":ChatMessageInteractiveFileNodeTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
