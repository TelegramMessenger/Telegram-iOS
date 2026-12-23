load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# The message widget runtime extension's requests and replies, shared by the app and the extension (Foundation and the
# core's values, WidgetCoreValues).
swift_library(
    name = "WidgetExtensionProtocol",
    module_name = "WidgetExtensionProtocol",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = ["//submodules/TelegramUI/Components/MessageWidget/WidgetCoreValues"],
    visibility = [
        "//submodules/TelegramUI/Components/MessageWidget:__subpackages__",
        "//Telegram:__pkg__",
        "//submodules/DebugSettingsUI:__pkg__",
        "//Tests/WidgetHarness:__pkg__",
    ],
)

# Host (macOS) test: `./build-input/bazel-9.2.0-darwin-arm64 test
# //submodules/TelegramUI/Components/MessageWidget/WidgetExtensionProtocol:WidgetExtensionProtocolTests`.
swift_test(
    name = "WidgetExtensionProtocolTests",
    srcs = ["Tests/WidgetExtensionProtocolTests.swift"],
    copts = ["-warnings-as-errors"],
    deps = [":WidgetExtensionProtocol"],
)
