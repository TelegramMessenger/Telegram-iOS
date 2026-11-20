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
)

swift_test(
    name = "ChatInputDictationEngineTests",
    # Alone: the replay tests play clips in real time through tinyasr and tinylid (a switch, a stand-in's hand-over),
    # so they need the CPU. Beside three iOS test targets on a busy Mac, en→ru wrote no Russian and a hand-over ran past
    # the 300 s limit; alone the suite passes in ~110 s.
    tags = ["exclusive"],
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    data = [
        ":clips",
        "//third-party/tinyasr:models",
        "//third-party/tinylid:model",
    ],
    deps = [
        ":ChatInputDictationEngine",
    ],
)
