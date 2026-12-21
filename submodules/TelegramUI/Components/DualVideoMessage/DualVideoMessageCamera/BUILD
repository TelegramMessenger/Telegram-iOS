load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

# Video message v2: the dual round video's capture (both cameras, the microphone through the app's audio session),
# the pipeline that feeds them to `DualRoundVideoRendering` and the opaque .mp4 writer, ported from the
# prototype (DualVideoMessages), and its recording screen behind the Display wrapper
# `DualVideoMessageCameraScreen`; the layout model is `DualRoundVideoModel`.
filegroup(
    name = "DualVideoMessageCameraResources",
    srcs = glob([
        "Resources/**/*",
    ]),
    visibility = ["//visibility:public"],
)

swift_library(
    name = "DualVideoMessageCamera",
    module_name = "DualVideoMessageCamera",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoFile",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoMessageData",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoRendering",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoPlayback",
        "//submodules/Display",
        "//submodules/AppBundle",
        "//submodules/AsyncDisplayKit",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/AccountContext",
        "//submodules/TelegramPresentationData",
        "//submodules/TelegramAudio",
        "//submodules/ComponentFlow",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/AnimatedStickerNode",
        "//submodules/TelegramAnimatedStickerNode",
        "//submodules/TelegramUIPreferences",
        "//submodules/MediaResources",
        "//submodules/Utils/DeviceModel",
        # (The chat's send menu shows the preview's circle: `DualVideoMessageSendMenuPreview`.)
        "//submodules/ChatSendMessageActionUI",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "DualVideoMessageCameraTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":DualVideoMessageCamera",
        "//submodules/Display",
        "//submodules/AccountContext",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoFile",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoMessageData",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoPlayback",
        "//submodules/MediaResources",
        "//submodules/TelegramCore",
        "//submodules/AsyncDisplayKit",
    ],
)

ios_test_runner(
    name = "DualVideoMessageCameraTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "DualVideoMessageCameraTests",
    minimum_os_version = "15.0",
    runner = ":DualVideoMessageCameraTestRunner",
    deps = [
        ":DualVideoMessageCameraTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
