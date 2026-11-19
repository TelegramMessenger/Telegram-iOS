load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

# Chat list v2's list host on CoreList and its header bake (docs/superpowers/specs/2026-11-18-chat-list-v2-design.md,
# sections 8 and 9): UIKit and CoreList only, so a logic test links it.
swift_library(
    name = "ChatListV2ListHost",
    module_name = "ChatListV2ListHost",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramUI/Components/CoreList:CoreList",
        "//submodules/TelegramUI/Components/ChatList/ChatListV2Model:ChatListV2Model",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "ChatListV2ListHostTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":ChatListV2ListHost",
        "//submodules/TelegramUI/Components/CoreList:CoreList",
        "//submodules/TelegramUI/Components/ChatList/ChatListV2Model:ChatListV2Model",
    ],
)

ios_test_runner(
    name = "ChatListV2ListHostTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ChatListV2ListHostTests",
    minimum_os_version = "15.0",
    runner = ":ChatListV2ListHostTestRunner",
    deps = [
        ":ChatListV2ListHostTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
