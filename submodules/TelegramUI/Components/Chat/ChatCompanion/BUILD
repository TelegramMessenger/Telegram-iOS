load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "ChatCompanion",
    module_name = "ChatCompanion",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/CompanionRenderer",
        "//submodules/MetalEngine",
        "//submodules/Display",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "ChatCompanionTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":ChatCompanion",
    ],
)

# The runner MUST pin a real device/OS: the default runner picks an invalid
# device and the test process exits 15.
ios_test_runner(
    name = "ChatCompanionTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ChatCompanionTests",
    minimum_os_version = "15.0",
    runner = ":ChatCompanionTestRunner",
    deps = [
        ":ChatCompanionTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
