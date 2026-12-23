load("@build_bazel_rules_swift//swift:swift.bzl", "swift_binary", "swift_library", "swift_test")
load("@build_bazel_rules_swift//swift:swift_interop_hint.bzl", "swift_interop_hint")
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_test.bzl", "cc_test")

# The new broadcast player in the tgcalls testbench (broadcast Plan 5): a host binary taking tgcalls_cli's broadcast
# flags, so tools/cli/run-broadcast-baseline.sh --cli runs it. See CLAUDE.md.

RUNNER_CXX_COPTS = [
    "-Isubmodules/TgVoipWebrtc/tgcalls/tgcalls",
    "-Isubmodules/TgVoipWebrtc/tgcalls/tools/cli",
    "-Isubmodules/TgVoipWebrtc/BroadcastAudio",
    "-Isubmodules/TgVoipWebrtc/BroadcastMedia",
    "-Ithird-party/webrtc/webrtc",
    "-Ithird-party/webrtc/dependencies",
    "-Ithird-party/webrtc/absl",
    "-Ithird-party/libyuv",
    "-DRTC_ENABLE_VP9",
    "-DNDEBUG",
    "-DWEBRTC_MAC",
    "-DWEBRTC_POSIX",
    "-std=c++20",
    "-w",
]

RUNNER_LINKOPTS = [
    "-framework", "CoreFoundation",
    "-framework", "CoreMedia",
    "-framework", "CoreVideo",
    "-framework", "Security",
    "-framework", "VideoToolbox",
]

swift_interop_hint(
    name = "harness_swift",
    module_name = "BroadcastRunnerHarness",
)

# The testbench around the player: server, speakers, the listener's engine and device, detectors, report.
cc_library(
    name = "BroadcastRunnerHarness",
    srcs = ["Harness/BroadcastRunnerHarness.cpp"],
    hdrs = ["Harness/BroadcastRunnerHarness.h"],
    copts = RUNNER_CXX_COPTS,
    linkopts = RUNNER_LINKOPTS,
    aspect_hints = [":harness_swift"],
    deps = [
        "//submodules/TgVoipWebrtc:broadcast_audio_core",
        "//submodules/TgVoipWebrtc:broadcast_audio_core_c",
        "//submodules/TgVoipWebrtc:broadcast_media",
        "//submodules/TgVoipWebrtc:tgcalls_core",
        "//submodules/TgVoipWebrtc/tgcalls/tools/cli:broadcast_metrics",
        "//submodules/TgVoipWebrtc/tgcalls/tools/cli:broadcast_report",
        "//submodules/TgVoipWebrtc/tgcalls/tools/cli:broadcast_signals",
        "//submodules/TgVoipWebrtc/tgcalls/tools/cli:group_participant",
        "//submodules/TgVoipWebrtc/tgcalls/tools/go_sfu",
    ],
)

# The emulated server's parts read by the engine's decoders (their test-only reference copy): the old decoders are the
# format's specification, and the server's slice order is the metrics'. From tgcalls/tools/cli, which lost the
# decoders with broadcast (broadcast Plan 8).
cc_test(
    name = "broadcast_part_format_test",
    srcs = ["BroadcastPartFormatTest.cpp"],
    copts = RUNNER_CXX_COPTS,
    linkopts = RUNNER_LINKOPTS,
    data = ["//submodules/TgVoipWebrtc/tgcalls/tools/go_sfu:broadcast_fixtures"],
    deps = [
        "//submodules/TgVoipWebrtc:broadcast_engine_reference",
        "//submodules/TgVoipWebrtc/tgcalls/tools/cli:broadcast_signals",
        "//submodules/TgVoipWebrtc/tgcalls/tools/go_sfu",
        "//third-party/opus:opus",
    ],
)

cc_test(
    name = "harness_test",
    srcs = ["Harness/BroadcastRunnerHarnessTest.cpp"],
    copts = RUNNER_CXX_COPTS + ["-ITests/BroadcastRunner/Harness"],
    linkopts = RUNNER_LINKOPTS,
    data = ["//submodules/TgVoipWebrtc/tgcalls/tools/go_sfu:broadcast_fixtures"],
    deps = [":BroadcastRunnerHarness"],
)

# The player side (everything but main), for the binary and its tests. testonly: the unified stream's player is the
# lab's model of ChunkMediaPlayerV2 (BroadcastPlaybackTestSupport).
swift_library(
    name = "BroadcastRunnerCore",
    module_name = "BroadcastRunnerCore",
    testonly = True,
    srcs = glob(
        ["Sources/**/*.swift"],
        exclude = ["Sources/main.swift"],
    ),
    deps = [
        ":BroadcastRunnerHarness",
        "//submodules/BroadcastPlayback:BroadcastPlayback",
        "//submodules/BroadcastPlayback:BroadcastPlaybackTestSupport",
        "//submodules/HLSPlayback:HLSPlayback",
        "//submodules/TgVoipWebrtc:broadcast_audio_core_c",
        "//submodules/TgVoipWebrtc:broadcast_media_c",
    ],
)

swift_binary(
    name = "broadcast_runner",
    module_name = "broadcast_runner",
    testonly = True,
    srcs = ["Sources/main.swift"],
    linkopts = RUNNER_LINKOPTS,
    deps = [":BroadcastRunnerCore"],
)

# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //Tests/BroadcastRunner:BroadcastRunnerTests`.
swift_test(
    name = "BroadcastRunnerTests",
    srcs = glob(["Tests/**/*.swift"]),
    linkopts = RUNNER_LINKOPTS,
    deps = [
        ":BroadcastRunnerCore",
        ":BroadcastRunnerHarness",
        "//submodules/BroadcastPlayback:BroadcastPlayback",
        "//submodules/HLSPlayback:HLSPlayback",
    ],
)
