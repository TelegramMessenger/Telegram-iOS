load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

# The profile's beat analysis (slice 8c): an FFT over a whole track, onsets, a tempo and phase search — millions of
# operations a track. `-O` in every configuration, as GradientBackground: at `-Onone` it runs many times slower, on a
# background queue but still in the way of the music it dances to (root CLAUDE.md, "Per-module -O").
swift_library(
    name = "ProfileMusicAnalysis",
    module_name = "ProfileMusicAnalysis",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-O",
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/AudioFeatureExtraction",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "ProfileMusicAnalysisTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":ProfileMusicAnalysis",
        "//submodules/AudioFeatureExtraction",
    ],
)

ios_test_runner(
    name = "ProfileMusicAnalysisTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ProfileMusicAnalysisTests",
    minimum_os_version = "15.0",
    runner = ":ProfileMusicAnalysisTestRunner",
    deps = [
        ":ProfileMusicAnalysisTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
