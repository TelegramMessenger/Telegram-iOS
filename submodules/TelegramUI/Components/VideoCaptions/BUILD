load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Live captions in the video player: the audio track read apart from the player, recognized on the device in pieces, and
# the line drawn over the video. See CLAUDE.md.
swift_library(
    name = "VideoCaptions",
    module_name = "VideoCaptions",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/Display",
        "//submodules/TelegramCore",
        "//submodules/AccountContext",
        "//submodules/HLSPlayback",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictation",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine",
        "//submodules/TelegramUI/Components/MediaEditor/StoryCaptionsModel",
    ],
    visibility = [
        "//visibility:public",
    ],
)
