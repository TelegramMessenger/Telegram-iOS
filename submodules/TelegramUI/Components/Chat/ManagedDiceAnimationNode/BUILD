load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "ManagedDiceAnimationNode",
    module_name = "ManagedDiceAnimationNode",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display",
        "//submodules/AsyncDisplayKit",
        "//submodules/TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/AccountContext",
        "//submodules/StickerResources",
        "//submodules/ManagedAnimationNode",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "ManagedDiceAnimationNodeTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":ManagedDiceAnimationNode",
    ],
)

ios_test_runner(
    name = "ManagedDiceAnimationNodeTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ManagedDiceAnimationNodeTests",
    env = {"REUSE_GLOBAL_SIMULATOR": "1"},
    minimum_os_version = "15.0",
    runner = ":ManagedDiceAnimationNodeTestRunner",
    deps = [
        ":ManagedDiceAnimationNodeTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
