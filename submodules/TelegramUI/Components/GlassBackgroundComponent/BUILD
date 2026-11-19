load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "GlassBackgroundComponent",
    module_name = "GlassBackgroundComponent",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display",
        "//submodules/ComponentFlow",
        "//submodules/Components/ComponentDisplayAdapters",
        "//submodules/UIKitRuntimeUtils",
        "//submodules/AppBundle",
        "//submodules/TelegramUI/Components/MeshTransform",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "GlassBackgroundComponentTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":GlassBackgroundComponent",
    ],
)

ios_test_runner(
    name = "GlassBackgroundComponentTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "GlassBackgroundComponentTests",
    minimum_os_version = "15.0",
    runner = ":GlassBackgroundComponentTestRunner",
    deps = [
        ":GlassBackgroundComponentTestsLib",
    ],
)
