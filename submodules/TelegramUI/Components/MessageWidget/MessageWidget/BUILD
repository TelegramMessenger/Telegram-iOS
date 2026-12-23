load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "MessageWidget",
    module_name = "MessageWidget",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    # The runtime extension's host (MessageWidgetExtensionHost) uses ExtensionFoundation and XPC's Swift overlay, which
    # iOS 15 lacks: weak, so the app still launches there.
    linkopts = ["-Wl,-weak_framework,ExtensionFoundation", "-Wl,-weak-lswiftXPC"],
    deps = [
        "//submodules/TelegramUI/Components/MessageWidget/WidgetExtensionProtocol",
        # The core and its values (re-exported: MessageWidgetCoreExports.swift), shared with the runtime extension.
        "//submodules/TelegramUI/Components/MessageWidget/WidgetCoreKit",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetCoreValues",
        "//submodules/TelegramUI/Components/MessageWidget/MessageWidgetRendering",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeIOS",
        # Intl's locale data: widget-sandbox's iOS glue answers the runtime's `intl` requests.
        "//third-party/widget-sandbox:WidgetSandboxIntl",
    ],
    visibility = ["//visibility:public"],
)

swift_library(
    name = "MessageWidgetTestsLib",
    testonly = True,
    srcs = glob(["Tests/**/*.swift"]),
    deps = [
        ":MessageWidget",
        # The runtime extension's service in this process (ExtensionTestSupport.swift's in-memory channel).
        "//submodules/TelegramUI/Components/MessageWidget/WidgetExtensionProtocol",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeExtension:WidgetRuntimeExtensionLib",
        # InstanceTests reads the instance's renderer.
        "//submodules/TelegramUI/Components/MessageWidget/MessageWidgetRendering",
        # SnapshotTests feeds the tree renderer a session's trees.
        "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeIOS",
    ],
)

ios_test_runner(
    name = "MessageWidgetTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "MessageWidgetTests",
    minimum_os_version = "15.0",
    runner = ":MessageWidgetTestRunner",
    resources = [
        "//submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures",
        # widget-sandbox's corpus by folder, at corpus/<folder>/ in the bundle (WidgetCorpus.swift).
        "//third-party/widget-sandbox:WidgetCorpus",
        # widget-sandbox's conformance set, at conformance/ in the bundle (ChannelTests).
        "//third-party/widget-sandbox:WidgetConformance",
    ],
    deps = [":MessageWidgetTestsLib"],
    visibility = ["//visibility:public"],
)

swift_library(
    name = "MessageWidgetCorpusTestsLib",
    testonly = True,
    srcs = glob(["CorpusTests/*.swift"]) + ["Tests/TestSupport.swift", "Tests/WidgetCorpus.swift", "Tests/ExtensionTestSupport.swift"],
    deps = [
        ":MessageWidget",
        "//submodules/TelegramUI/Components/MessageWidget/MessageWidgetRendering",
        # The transports' equality gate runs the runtime extension's service in this process.
        "//submodules/TelegramUI/Components/MessageWidget/WidgetExtensionProtocol",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeExtension:WidgetRuntimeExtensionLib",
    ],
)

ios_unit_test(
    name = "MessageWidgetCorpusTests",
    minimum_os_version = "15.0",
    runner = ":MessageWidgetTestRunner",
    # The corpus check boots ~230 widgets with taps and timers: minutes, not the main suite's seconds.
    size = "large",
    resources = [
        "//submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures",
        "//third-party/widget-sandbox:WidgetCorpus",
    ],
    deps = [":MessageWidgetCorpusTestsLib"],
    visibility = ["//visibility:public"],
)

# The corpus by engine (the replaceable-engine design's §10, M3): MessageWidgetCorpusTests runs the app's default, JSC;
# WR_TEST_ENGINE forces one (CorpusTests.engineOverride). The whole check on JSC on the newest stable simulator (27.0)
# and on QuickJS, the fallback engine; JSC's boot on each other installed iOS. Manual.
ios_test_runner(
    name = "MessageWidgetJSCTestRunner_iOS27_0",
    device_type = "iPhone 18 Pro",
    os_version = "27.0",
)

ios_unit_test(
    name = "MessageWidgetCorpusTests_QuickJS",
    minimum_os_version = "15.0",
    runner = ":MessageWidgetTestRunner",
    size = "large",
    env = {"WR_TEST_ENGINE": "quickjs"},
    tags = ["manual"],
    resources = [
        "//submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures",
        "//third-party/widget-sandbox:WidgetCorpus",
    ],
    deps = [":MessageWidgetCorpusTestsLib"],
)

ios_unit_test(
    name = "MessageWidgetCorpusTests_JSC",
    minimum_os_version = "15.0",
    runner = ":MessageWidgetJSCTestRunner_iOS27_0",
    size = "large",
    env = {"WR_TEST_ENGINE": "jsc"},
    tags = ["manual"],
    resources = [
        "//submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures",
        "//third-party/widget-sandbox:WidgetCorpus",
    ],
    deps = [":MessageWidgetCorpusTestsLib"],
)

MESSAGE_WIDGET_JSC_BOOT_MATRIX = [
    ("18.6", "iPhone 16"),
    ("26.0", "iPhone 17"),
    ("26.5", "iPhone 17"),
    ("27.1", "iPhone Duo"),
]

[ios_test_runner(
    name = "MessageWidgetJSCTestRunner_iOS" + version.replace(".", "_"),
    device_type = device,
    os_version = version,
) for (version, device) in MESSAGE_WIDGET_JSC_BOOT_MATRIX]

[ios_unit_test(
    name = "MessageWidgetCorpusBootTests_JSC_iOS" + version.replace(".", "_"),
    minimum_os_version = "15.0",
    runner = ":MessageWidgetJSCTestRunner_iOS" + version.replace(".", "_"),
    size = "large",
    env = {
        "WR_CORPUS_TESTS": "boot",
        "WR_TEST_ENGINE": "jsc",
    },
    tags = ["manual"],
    resources = [
        "//submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures",
        "//third-party/widget-sandbox:WidgetCorpus",
    ],
    deps = [":MessageWidgetCorpusTestsLib"],
) for (version, _device) in MESSAGE_WIDGET_JSC_BOOT_MATRIX]
