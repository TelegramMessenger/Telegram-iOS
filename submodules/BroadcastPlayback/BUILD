load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "BroadcastPlayback",
    module_name = "BroadcastPlayback",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/HLSPlayback:HLSPlayback",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Models shared by the lab's tests and the testbench runner (Tests/BroadcastRunner): ChunkMediaPlayerV2's model.
swift_library(
    name = "BroadcastPlaybackTestSupport",
    module_name = "BroadcastPlaybackTestSupport",
    testonly = True,
    srcs = glob([
        "TestSupport/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":BroadcastPlayback",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test: the module needs nothing but Foundation and HLSPlayback.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/BroadcastPlayback:BroadcastPlaybackTests`.
swift_test(
    name = "BroadcastPlaybackTests",
    # About 75 s alone (the lab), past the default 300 s beside other tests.
    size = "large",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":BroadcastPlayback",
        ":BroadcastPlaybackTestSupport",
        "//submodules/HLSPlayback:HLSPlayback",
    ],
)
