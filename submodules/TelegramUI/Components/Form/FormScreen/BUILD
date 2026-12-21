load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_application", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")
load("@rules_shell//shell:sh_binary.bzl", "sh_binary")
load("//build-system/bazel-utils:plist_fragment.bzl",
    "plist_fragment",
)

# The ComponentFlow form screen (docs/superpowers/specs/2026-12-18-componentflow-form-screens-design.md): every
# settings-style screen is built on it, with one set of row kinds rendered in one place. Guide: ../CLAUDE.md.
swift_library(
    name = "FormScreen",
    module_name = "FormScreen",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display:Display",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/Markdown:Markdown",
        "//submodules/ProgressNavigationButtonNode:ProgressNavigationButtonNode",
        "//submodules/Components/ViewControllerComponent:ViewControllerComponent",
        "//submodules/Components/MultilineTextComponent:MultilineTextComponent",
        "//submodules/TelegramUI/Components/ListActionItemComponent:ListActionItemComponent",
        "//submodules/TelegramUI/Components/ListItemSliderSelectorComponent:ListItemSliderSelectorComponent",
        "//submodules/TelegramUI/Components/ListSectionComponent:ListSectionComponent",
        "//submodules/TelegramUI/Components/CoreList:CoreList",
        "//submodules/TelegramUI/Components/CoreListComponentHost:CoreListComponentHost",
        "//submodules/TelegramUI/Components/Form/FormLayout:FormLayout",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "FormScreenTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":FormScreen",
        "//submodules/Display:Display",
        "//submodules/UIKitRuntimeUtils:UIKitRuntimeUtils",
        "//submodules/ProgressNavigationButtonNode:ProgressNavigationButtonNode",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/TelegramUI/Components/ListActionItemComponent:ListActionItemComponent",
        "//submodules/TelegramUI/Components/CoreList:CoreList",
        "//submodules/TelegramUI/Components/CoreListComponentHost:CoreListComponentHost",
        "//submodules/TelegramUI/Components/Form/FormLayout:FormLayout",
        "//submodules/Components/MultilineTextComponent:MultilineTextComponent",
    ],
)

ios_test_runner(
    name = "FormScreenTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

# Run with `Make.py test --target //submodules/TelegramUI/Components/Form/FormScreen:FormScreenTests`.
ios_unit_test(
    name = "FormScreenTests",
    minimum_os_version = "15.0",
    runner = ":FormScreenTestRunner",
    deps = [
        ":FormScreenTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# The slider row's tests, in a host app: a native iOS 26 `UISlider` in a logic test (no app) leaves UIKit a commit
# handler that traps on the next run loop turn, which would take down every test after it in FormScreenTests.
# Run with `Make.py test --target //submodules/TelegramUI/Components/Form/FormScreen:FormSliderTests`.
swift_library(
    name = "FormSliderTestsLib",
    testonly = True,
    srcs = glob([
        "HostedTests/**/*.swift",
    ]),
    deps = [
        ":FormScreen",
        "//submodules/Display:Display",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TelegramUI/Components/ListItemSliderSelectorComponent:ListItemSliderSelectorComponent",
    ],
)

swift_library(
    name = "FormSliderTestHostLib",
    testonly = True,
    srcs = [
        "TestHost/FormSliderTestHost.swift",
    ],
    deps = [
        ":FormScreen",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TelegramUI/Components/ListItemSliderSelectorComponent:ListItemSliderSelectorComponent",
    ],
)

plist_fragment(
    name = "FormSliderTestHostInfoPlist",
    extension = "plist",
    template = """
    <key>CFBundleIdentifier</key>
    <string>org.telegram.FormSliderTestHost</string>
    <key>CFBundleName</key>
    <string>FormSliderTestHost</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>UILaunchScreen</key>
    <dict/>
    """
)

ios_application(
    name = "FormSliderTestHost",
    testonly = True,
    bundle_id = "org.telegram.FormSliderTestHost",
    families = ["iphone"],
    minimum_os_version = "15.0",
    infoplists = [":FormSliderTestHostInfoPlist"],
    deps = [
        "//Tests/Common:Main",
        ":FormSliderTestHostLib",
    ],
)

# The reused test simulator would otherwise keep the previous host build, and with it the previous code under test.
sh_binary(
    name = "UninstallFormSliderTestHost",
    srcs = ["TestHost/uninstall_test_host.sh"],
)

ios_test_runner(
    name = "FormSliderTestRunner",
    pre_action = ":UninstallFormSliderTestHost",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "FormSliderTests",
    # A hosted test boots its simulator and launches the host: xctestrunner retries a stuck launch up to three times,
    # which the default 300 s cut short on a busy machine.
    timeout = "long",
    minimum_os_version = "15.0",
    # One reused simulator ("BAZEL_TEST_<device>_<os>") instead of a fresh one per run.
    env = {"REUSE_GLOBAL_SIMULATOR": "1"},
    runner = ":FormSliderTestRunner",
    test_host = ":FormSliderTestHost",
    deps = [
        ":FormSliderTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
