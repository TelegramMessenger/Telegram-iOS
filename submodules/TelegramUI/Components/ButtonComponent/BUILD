load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "ButtonComponent",
    module_name = "ButtonComponent",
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
        "//submodules/TelegramUI/Components/AnimatedTextComponent",
        "//submodules/ActivityIndicator",
        "//submodules/ShimmerEffect",
        "//submodules/Components/BundleIconComponent",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "ButtonComponentTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":ButtonComponent",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/Display:Display",
    ],
)

# The runner MUST pin a real device/OS: the default runner picks an invalid
# device and the test process exits 15.
ios_test_runner(
    name = "ButtonComponentTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ButtonComponentTests",
    minimum_os_version = "15.0",
    runner = ":ButtonComponentTestRunner",
    deps = [
        ":ButtonComponentTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
