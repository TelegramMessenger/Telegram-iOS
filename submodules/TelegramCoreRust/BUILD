load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:resources.bzl", "apple_resource_group")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

apple_resource_group(
    name = "ReplayFixtures",
    structured_resources = glob(["SwiftTests/TelegramCoreRustTests/Fixtures/*/cases.jsonl"]),
)

swift_library(
    name = "TelegramCoreRustTestsLib",
    testonly = True,
    srcs = glob(["SwiftTests/TelegramCoreRustTests/*.swift"]),
    data = [":ReplayFixtures"],
    deps = [
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/Postbox:Postbox",
        "//submodules/EncryptionProvider:EncryptionProvider",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/MTProtoRustEngine/Primitives:NetworkPrimitives",
    ],
)

ios_test_runner(
    name = "ReplayRunner",
    device_type = "iPhone 17",
    os_version = "27.2",
)

ios_unit_test(
    name = "TelegramCoreRustTests",
    minimum_os_version = "15.0",
    runner = ":ReplayRunner",
    deps = [":TelegramCoreRustTestsLib"],
)
