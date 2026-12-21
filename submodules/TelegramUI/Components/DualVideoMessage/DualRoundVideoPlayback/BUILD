load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

# Video message v2: plays the side-by-side file in layers. Each camera's layer shows its side of the decoded frame
# (`contentsRect`, the frame's IOSurface as contents, no copy), masked to its outline from the replayed layout, with
# the glass rim's lines and the PiP's shadow as overlay layers. No Metal: the screen's compositor draws it.
swift_library(
    name = "DualRoundVideoPlayback",
    module_name = "DualRoundVideoPlayback",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoFile",
        "//submodules/Display",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/UIKitRuntimeUtils",
        "//submodules/TelegramUniversalVideoContent",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "DualRoundVideoPlaybackTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":DualRoundVideoPlayback",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
    ],
)

ios_test_runner(
    name = "DualRoundVideoPlaybackTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "DualRoundVideoPlaybackTests",
    minimum_os_version = "15.0",
    runner = ":DualRoundVideoPlaybackTestRunner",
    deps = [
        ":DualRoundVideoPlaybackTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
