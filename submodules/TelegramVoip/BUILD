load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "TelegramVoip",
    module_name = "TelegramVoip",
    srcs = glob([
        "Sources/**/*.swift",
    ], exclude = [
        "Sources/macOS/**/*",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/TgVoipWebrtc:TgVoipWebrtc",
        "//submodules/FFMpegBinding",
        "//submodules/ManagedFile",
        "//submodules/AppBundle",
        "//submodules/BroadcastPlayback:BroadcastPlayback",
        "//submodules/HLSPlayback:HLSPlayback",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# The broadcast player's platform (fetches, decoders, audio core, video): broadcast Plan 6.
swift_library(
    name = "TelegramVoipTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":TelegramVoip",
        "//submodules/BroadcastPlayback:BroadcastPlayback",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TgVoipWebrtc:TgVoipWebrtc",
    ],
)

ios_test_runner(
    name = "TelegramVoipTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "TelegramVoipTests",
    minimum_os_version = "15.0",
    runner = ":TelegramVoipTestRunner",
    resources = [
        "Tests/Fixtures/listener-audio.ogg",
        "//submodules/TgVoipWebrtc:BroadcastMedia/Tests/fixtures/h264.mp4",
    ],
    deps = [
        ":TelegramVoipTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
