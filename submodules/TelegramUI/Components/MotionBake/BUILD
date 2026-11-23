load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

# A layer subtree recorded onto a scroll motion's timeline and played on the render server (chat list v2's header,
# News's header): UIKit and CoreList only, so a logic test links it.
swift_library(
    name = "MotionBake",
    module_name = "MotionBake",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramUI/Components/CoreList:CoreList",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "MotionBakeTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":MotionBake",
        "//submodules/TelegramUI/Components/CoreList:CoreList",
    ],
)

ios_test_runner(
    name = "MotionBakeTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "MotionBakeTests",
    minimum_os_version = "15.0",
    runner = ":MotionBakeTestRunner",
    deps = [
        ":MotionBakeTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
