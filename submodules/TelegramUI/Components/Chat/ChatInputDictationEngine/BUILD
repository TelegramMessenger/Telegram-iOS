load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# The dictation's engine: Swift over tinyasr and tinylid, and the policy (language choice, audio keeping, the
# coordinator). Foundation only, so it runs as a host test with the real models:
# `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/Chat/ChatInputDictationEngine:ChatInputDictationEngineTests`.
# See CLAUDE.md.
swift_library(
    name = "ChatInputDictationEngine",
    module_name = "ChatInputDictationEngine",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//third-party/tinyasr:TinyASR",
        "//third-party/tinylid:TinyLID",
    ],
    visibility = [
        "//visibility:public",
    ],
)

filegroup(
    name = "clips",
    srcs = glob(["Tests/Clips/*.wav"]),
    visibility = ["//submodules/TelegramUI/Components/Chat/ChatInputDictationGPU:__pkg__"],
)

# Real speech for tinyasr's own VAD test (`//third-party/tinyasr:tinyasr_unit_tests`, `TINYASR_TEST_SPEECH`).
exports_files(
    ["Tests/Clips/en-talk.wav"],
    visibility = ["//third-party/tinyasr:__pkg__"],
)

# The tests' resources (models unzipped once a run, clips), compiled into the GPU encoder's tests too.
exports_files(
    ["Tests/TestResources.swift"],
    visibility = ["//submodules/TelegramUI/Components/Chat/ChatInputDictationGPU:__pkg__"],
)

# The golden transcripts `FileGoldenTests` compares with (recorded with tinyasr as pinned, before the patches).
filegroup(
    name = "goldens",
    srcs = glob(["Tests/Goldens/*.txt"], allow_empty = True),
)

swift_test(
    name = "ChatInputDictationEngineTests",
    # Alone: the replay tests play clips in real time through tinyasr and tinylid (a switch, a stand-in's hand-over),
    # so they need the CPU. Beside three iOS test targets on a busy Mac, en→ru wrote no Russian and a hand-over ran past
    # the 300 s limit; alone the suite passed in ~110 s, and in 255-317 s on a busy Mac by 2026-12-04 (366 tests), so its
    # limit is 900 s.
    tags = ["exclusive"],
    timeout = "long",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    data = [
        ":clips",
        ":goldens",
        "//third-party/tinyasr:models",
        "//third-party/tinylid:model",
    ],
    deps = [
        ":ChatInputDictationEngine",
    ],
)
