load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# On-device transcription of voice and video messages with tinyasr (the spec:
# docs/superpowers/specs/2026-11-11-tinyasr-message-transcription-design.md). The logic is in
# ChatInputDictationEngine (host-tested); this module wires it to AccountContext. See that module's CLAUDE.md.
swift_library(
    name = "ChatMessageLocalTranscription",
    module_name = "ChatMessageLocalTranscription",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/AccountContext",
        "//submodules/TelegramUIPreferences",
        "//submodules/Media/ConvertOpusToAAC",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictation",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine",
    ],
    visibility = [
        "//visibility:public",
    ],
)
