load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")
load(
    "@build_bazel_rules_apple//apple:resources.bzl",
    "apple_resource_bundle",
)
load(
    "//build-system/bazel-utils:plist_fragment.bzl",
    "plist_fragment",
)

filegroup(
    name = "ChatInputDictationMetalSources",
    srcs = glob([
        "Metal/**/*.metal",
    ]),
    visibility = ["//visibility:public"],
)

plist_fragment(
    name = "ChatInputDictationMetalSourcesBundleInfoPlist",
    extension = "plist",
    template =
    """
    <key>CFBundleIdentifier</key>
    <string>org.telegram.ChatInputDictationMetalSources</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleName</key>
    <string>ChatInputDictation</string>
    """
)

apple_resource_bundle(
    name = "ChatInputDictationMetalSourcesBundle",
    infoplists = [
        ":ChatInputDictationMetalSourcesBundleInfoPlist",
    ],
    resources = [
        ":ChatInputDictationMetalSources",
    ],
)

swift_library(
    name = "ChatInputDictation",
    module_name = "ChatInputDictation",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    data = [
        ":ChatInputDictationMetalSourcesBundle",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationGPU:ChatInputDictationGPUShaders",
    ],
    deps = [
        "//submodules/Display",
        "//submodules/ComponentFlow",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/TelegramUIPreferences",
        "//submodules/TelegramAudio",
        "//submodules/TelegramPresentationData",
        "//submodules/AccountContext",
        "//submodules/AppBundle",
        "//submodules/MetalEngine",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/TelegramUI/Components/EmojiStatusComponent",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationGPU",
        "//submodules/OpusBinding",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "ChatInputDictationTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":ChatInputDictation",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/AccountContext",
        "//submodules/TelegramCore",
        "//submodules/TelegramUIPreferences",
        "//submodules/OpusBinding",
    ],
)

# The runner MUST pin a real device/OS: the default runner picks an invalid
# device and the test process exits 15.
ios_test_runner(
    name = "ChatInputDictationTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ChatInputDictationTests",
    minimum_os_version = "15.0",
    runner = ":ChatInputDictationTestRunner",
    deps = [
        ":ChatInputDictationTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
