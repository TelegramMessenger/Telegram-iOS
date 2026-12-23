load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "StoryFooterPanelComponent",
    module_name = "StoryFooterPanelComponent",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display",
        "//submodules/ComponentFlow",
        "//submodules/AppBundle",
        "//submodules/Components/BundleIconComponent",
        "//submodules/AnimatedAvatarSetNode",
        "//submodules/AccountContext",
        "//submodules/TelegramCore",
        "//submodules/TelegramUI/Components/MoreHeaderButton",
        "//submodules/SemanticStatusNode",
        "//submodules/AnimatedCountLabelNode",
        "//submodules/TelegramUI/Components/MessageInputActionButtonComponent",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "StoryFooterPanelComponentTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":StoryFooterPanelComponent",
        "//submodules/AnimatedCountLabelNode",
    ],
)

ios_test_runner(
    name = "StoryFooterPanelComponentTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "StoryFooterPanelComponentTests",
    minimum_os_version = "15.0",
    runner = ":StoryFooterPanelComponentTestRunner",
    deps = [
        ":StoryFooterPanelComponentTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
