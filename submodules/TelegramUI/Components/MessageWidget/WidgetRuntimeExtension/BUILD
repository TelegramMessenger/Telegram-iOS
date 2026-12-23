# The message widget runtime extension (Enhanced Security, ExtensionKit): its service, which boots widgets in a
# WRSession and answers the app's requests, and the macro that makes the extension bundle for a host app
# (extension.bzl). Design: docs/superpowers/specs/2026-11-12-message-widgets-enhanced-security-extension-design.md.
load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

exports_files(["Main/WidgetRuntimeExtensionMain.swift"])

swift_library(
    name = "WidgetRuntimeExtensionLib",
    module_name = "WidgetRuntimeExtensionLib",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = [
        "//submodules/TelegramUI/Components/MessageWidget/WidgetExtensionProtocol",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetCoreKit",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetCoreValues",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeIOS",
        "//third-party/widget-sandbox:WidgetSandboxIntl",
    ],
    visibility = [
        "//submodules/TelegramUI/Components/MessageWidget:__subpackages__",
        "//Telegram:__pkg__",
        "//Tests/WidgetHarness:__pkg__",
        "//submodules/DebugSettingsUI:__pkg__",
    ],
)

swift_library(
    name = "WidgetExtensionServiceTestsLib",
    testonly = True,
    srcs = glob(["Tests/**/*.swift"]),
    deps = [
        ":WidgetRuntimeExtensionLib",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetCoreKit",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetCoreValues",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetExtensionProtocol",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeIOS",
    ],
)

ios_test_runner(
    name = "WidgetExtensionServiceTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "WidgetExtensionServiceTests",
    minimum_os_version = "15.0",
    runner = ":WidgetExtensionServiceTestRunner",
    resources = ["//submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures"],
    deps = [":WidgetExtensionServiceTestsLib"],
)
