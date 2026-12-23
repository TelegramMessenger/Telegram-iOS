load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "PeerInfoRatingComponent",
    module_name = "PeerInfoRatingComponent",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display",
        "//submodules/ComponentFlow",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/Svg",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "PeerInfoRatingComponentTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    data = [
        "//submodules/TelegramUI:ProfileLevelResources",
    ],
    deps = [
        ":PeerInfoRatingComponent",
    ],
)

ios_test_runner(
    name = "PeerInfoRatingComponentTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "PeerInfoRatingComponentTests",
    minimum_os_version = "15.0",
    runner = ":PeerInfoRatingComponentTestRunner",
    deps = [
        ":PeerInfoRatingComponentTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
