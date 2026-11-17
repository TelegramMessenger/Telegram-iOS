load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_application", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")
load("@rules_shell//shell:sh_binary.bzl", "sh_binary")
load("//build-system/bazel-utils:plist_fragment.bzl",
    "plist_fragment",
)

swift_library(
    name = "SparseItemGrid",
    module_name = "SparseItemGrid",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/Display:Display",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/AnimationUI:AnimationUI",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/TelegramUI/Components/CoreList",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# The grid's tests run hosted in a bare app: the grid's engine and gestures want a window, and real views in a logic
# test (no app) leave UIKit a commit handler that traps when the process exits.
swift_library(
    name = "SparseItemGridTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":SparseItemGrid",
        "//submodules/Display:Display",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TelegramUI/Components/CoreList",
    ],
)

swift_library(
    name = "SparseItemGridTestHostLib",
    testonly = True,
    srcs = glob([
        "TestHost/*.swift",
    ]),
    deps = [
        ":SparseItemGrid",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
    ],
)

plist_fragment(
    name = "SparseItemGridTestHostInfoPlist",
    extension = "plist",
    template = """
    <key>CFBundleIdentifier</key>
    <string>org.telegram.SparseItemGridTestHost</string>
    <key>CFBundleName</key>
    <string>SparseItemGridTestHost</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>UILaunchScreen</key>
    <dict/>
    """
)

ios_application(
    name = "SparseItemGridTestHost",
    testonly = True,
    bundle_id = "org.telegram.SparseItemGridTestHost",
    families = ["iphone"],
    minimum_os_version = "15.0",
    infoplists = [":SparseItemGridTestHostInfoPlist"],
    deps = [
        "//Tests/Common:Main",
        ":SparseItemGridTestHostLib",
    ],
)

# The reused test simulator would otherwise keep the previous host build, and with it the previous code under test.
sh_binary(
    name = "UninstallSparseItemGridTestHost",
    srcs = ["TestHost/uninstall_test_host.sh"],
)

ios_test_runner(
    name = "SparseItemGridTestRunner",
    pre_action = ":UninstallSparseItemGridTestHost",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "SparseItemGridTests",
    # A hosted test boots its simulator and launches the host: xctestrunner retries a stuck launch up to three times,
    # which the default 300 s cut short on a busy machine.
    timeout = "long",
    minimum_os_version = "15.0",
    # One reused simulator ("BAZEL_TEST_<device>_<os>") instead of a fresh one per run: a fresh one cost minutes per run
    # (a 60 s boot wait and stuck xcodebuild launches retried at 150 s each) for under a second of tests.
    env = {"REUSE_GLOBAL_SIMULATOR": "1"},
    runner = ":SparseItemGridTestRunner",
    test_host = ":SparseItemGridTestHost",
    deps = [
        ":SparseItemGridTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
