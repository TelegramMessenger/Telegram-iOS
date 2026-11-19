load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# An audio stream's per-frame features (an FFT of 2048 with a hop of 512: the bass's and the level's power, the spectral
# flux), shared by the media player's on-demand analysis tap and the profile's beat analysis. `-O` in every configuration,
# as GradientBackground: the per-bin loop runs 86 times a second of audio and at `-Onone` it would be many times slower
# (root CLAUDE.md, "Per-module -O").
swift_library(
    name = "AudioFeatureExtraction",
    module_name = "AudioFeatureExtraction",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-O",
        "-warnings-as-errors",
    ],
    visibility = [
        "//visibility:public",
    ],
)
