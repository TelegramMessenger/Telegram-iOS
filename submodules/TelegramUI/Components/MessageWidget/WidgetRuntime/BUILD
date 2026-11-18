load("@bazel_skylib//lib:selects.bzl", "selects")
load("@rules_cc//cc:cc_library.bzl", "cc_library")
load("@rules_cc//cc:cc_test.bzl", "cc_test")
load("@rules_shell//shell:sh_test.bzl", "sh_test")

# The message-widget native runtime (docs/message-widgets-native-runtime.md): a
# C++ DOM whose nodes are its JavaScript engine's objects, reached through the engine layer (Sources/Engine/), with
# bindings generated from WebIDL by //build-system/WidgetIDL. Optimized
# in every configuration, as quickjs-ng and the litehtml fork are: its work runs inside the chat's layout waits.
# Host tests: ./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/MessageWidget/WidgetRuntime/...
WR_COPTS = [
    "-std=c++20",
    "-O2",
    "-Wall",
    "-Wextra",
    "-Werror",
    "-Wno-unused-parameter",
    "-Wno-missing-field-initializers",
]

# The engine layer (docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md, §4) with the
# runtime core it is one layer with (Sources/Engine/ includes Runtime.h and Support's headers; Runtime.cpp calls through
# Cx): engine-neutral, with no engine's headers. build-system/Make/QuickJSImportCheck.py keeps it so.
cc_library(
    name = "WidgetRuntimeEngine",
    srcs = glob(
        ["Sources/Support/*.cpp", "Sources/Runtime/*.cpp", "Sources/Engine/*.cpp"],
        exclude = ["Sources/Engine/Engines.cpp"],
    ),
    hdrs = glob(["Sources/Support/*.h", "Sources/Runtime/*.h", "Sources/Engine/*.h"]),
    includes = ["."],
    copts = WR_COPTS,
    deps = [
        # The layout-query limits (Runtime::queryLimitHit, queryLimitReason).
        "//third-party/widget-sandbox:CpuBudget",
    ],
)

# The QuickJS backend (Sources/Engine/QuickJS/): the only target that depends on quickjs-ng. Its parts over the DOM
# (Bindings/, Intl/) and the generated QuickJS glue are built with WidgetRuntime, whose headers they use.
cc_library(
    name = "WidgetRuntimeQuickJS",
    srcs = glob(["Sources/Engine/QuickJS/*.cpp"]),
    hdrs = glob(["Sources/Engine/QuickJS/*.h"]),
    includes = ["."],
    copts = WR_COPTS,
    deps = [
        ":WidgetRuntimeEngine",
        "//third-party/quickjs-ng:quickjs",
    ],
)

# The JSC backend (spec D11): in host builds and builds with --define=wr_engine_jsc=1; with neither, no JSC code or
# import is in the binary and EngineKind::JSC makes a QuickJS context.
config_setting(
    name = "wr_engine_jsc_define",
    define_values = {"wr_engine_jsc": "1"},
)

config_setting(
    name = "macos_host",
    constraint_values = ["@platforms//os:macos"],
)

selects.config_setting_group(
    name = "wr_engine_jsc",
    match_any = [":wr_engine_jsc_define", ":macos_host"],
)

# The JSC backend (Sources/Engine/JSC/): the only target that includes JavaScriptCore.
cc_library(
    name = "WidgetRuntimeJSC",
    srcs = glob(["Sources/Engine/JSC/*.cpp"]),
    hdrs = glob(["Sources/Engine/JSC/*.h"]),
    includes = ["."],
    copts = WR_COPTS,
    linkopts = ["-framework", "JavaScriptCore"],
    deps = [":WidgetRuntimeEngine"],
)

# The engine layer over every backend: the selector that makes a runtime's context by its EngineKind
# (Sources/Engine/Engines.cpp, createContext).
cc_library(
    name = "WidgetRuntimeSupport",
    srcs = ["Sources/Engine/Engines.cpp"],
    includes = ["."],
    copts = WR_COPTS,
    local_defines = select({
        ":wr_engine_jsc": ["WR_ENGINE_JSC"],
        "//conditions:default": [],
    }),
    deps = [
        ":WidgetRuntimeEngine",
        ":WidgetRuntimeQuickJS",
    ] + select({
        ":wr_engine_jsc": [":WidgetRuntimeJSC"],
        "//conditions:default": [],
    }),
)

genrule(
    name = "TestBindingsGenerated",
    testonly = True,
    srcs = ["Tests/IDL/test.webidl"],
    outs = [
        "Generated/TestBindings.h",
        "Generated/TestBindings.cpp",
        "Generated/QuickJSTestBindings.h",
        "Generated/QuickJSTestBindings.cpp",
        "Generated/ValueAPITestBindings.h",
        "Generated/ValueAPITestBindings.cpp",
    ],
    tools = ["//build-system/WidgetIDL"],
    cmd = " ".join([
        "$(execpath //build-system/WidgetIDL)",
        "--impl-namespace wr::testidl",
        "--table-namespace wr::testidl",
        "--header-name Generated/TestBindings.h",
        "--include Tests/QuickJS/TestImpl.h",
        "--output-header $(location Generated/TestBindings.h)",
        "--output-source $(location Generated/TestBindings.cpp)",
        "--engine quickjs",
        "--engine valueapi",
        "--output-quickjs-header $(location Generated/QuickJSTestBindings.h)",
        "--output-quickjs-source $(location Generated/QuickJSTestBindings.cpp)",
        "--output-valueapi-header $(location Generated/ValueAPITestBindings.h)",
        "--output-valueapi-source $(location Generated/ValueAPITestBindings.cpp)",
        "$(location Tests/IDL/test.webidl)",
    ]),
)

cc_library(
    name = "WidgetRuntimeTestBindings",
    testonly = True,
    srcs = ["Generated/TestBindings.cpp", "Generated/QuickJSTestBindings.cpp", "Generated/ValueAPITestBindings.cpp", "Tests/QuickJS/TestImpl.cpp"],
    hdrs = ["Generated/TestBindings.h", "Generated/QuickJSTestBindings.h", "Generated/ValueAPITestBindings.h", "Tests/QuickJS/TestImpl.h"],
    includes = ["."],
    copts = WR_COPTS,
    deps = [":WidgetRuntimeSupport"],
)

cc_library(
    name = "WidgetRuntimeTestSupport",
    testonly = True,
    srcs = ["Tests/JSHarness.cpp", "Tests/TestMain.cpp"],
    hdrs = ["Tests/JSHarness.h", "Tests/wr_test.h"],
    includes = ["."],
    copts = WR_COPTS,
    deps = [":WidgetRuntimeSupport"],
)

cc_test(
    name = "WidgetRuntimeBindingTests",
    srcs = ["Tests/QuickJS/BindingTests.cpp"],
    copts = WR_COPTS,
    deps = [
        ":WidgetRuntimeTestBindings",
        ":WidgetRuntimeTestSupport",
    ],
)

genrule(
    name = "BindingsGenerated",
    srcs = ["IDL/dom.webidl", "IDL/html.webidl", "IDL/events.webidl", "IDL/hr-time.webidl", "IDL/window.webidl", "IDL/webidl.webidl", "IDL/telegram.webidl", "IDL/cssom.webidl", "IDL/cssom-properties.webidl", "IDL/cssom-view.webidl", "IDL/resize-observer.webidl", "IDL/intersection-observer.webidl", "IDL/inert.webidl", "IDL/storage.webidl", "IDL/builtins.webidl", "IDL/canvas.webidl", "IDL/web-animations.webidl", "IDL/css-animations.webidl"],
    outs = [
        "Generated/Bindings.h",
        "Generated/Bindings.cpp",
        "Generated/QuickJSBindings.h",
        "Generated/QuickJSBindings.cpp",
        "Generated/ValueAPIBindings.h",
        "Generated/ValueAPIBindings.cpp",
    ],
    tools = ["//build-system/WidgetIDL"],
    cmd = " ".join([
        "$(execpath //build-system/WidgetIDL)",
        "--impl-namespace wr",
        "--table-namespace wr::idl",
        "--header-name Generated/Bindings.h",
        "--include Sources/DOM/DOM.h",
        "--include Sources/Events/Events.h",
        "--include Sources/Host/Globals.h",
        "--include Sources/Canvas/Canvas.h",
        "--include Sources/Animation/WebAnimations.h",
        "--output-header $(location Generated/Bindings.h)",
        "--output-source $(location Generated/Bindings.cpp)",
        "--engine quickjs",
        "--engine valueapi",
        "--output-quickjs-header $(location Generated/QuickJSBindings.h)",
        "--output-quickjs-source $(location Generated/QuickJSBindings.cpp)",
        "--output-valueapi-header $(location Generated/ValueAPIBindings.h)",
        "--output-valueapi-source $(location Generated/ValueAPIBindings.cpp)",
        "$(location IDL/dom.webidl)",
        "$(location IDL/html.webidl)",
        "$(location IDL/events.webidl)",
        "$(location IDL/hr-time.webidl)",
        "$(location IDL/window.webidl)",
        "$(location IDL/webidl.webidl)",
        "$(location IDL/telegram.webidl)",
        "$(location IDL/cssom.webidl)",
        "$(location IDL/cssom-properties.webidl)",
        "$(location IDL/cssom-view.webidl)",
        "$(location IDL/resize-observer.webidl)",
        "$(location IDL/intersection-observer.webidl)",
        "$(location IDL/inert.webidl)",
        "$(location IDL/storage.webidl)",
        "$(location IDL/builtins.webidl)",
        "$(location IDL/canvas.webidl)",
        "$(location IDL/web-animations.webidl)",
        "$(location IDL/css-animations.webidl)",
    ]),
)

cc_library(
    name = "WidgetRuntime",
    srcs = glob([
        "Sources/Animation/*.cpp",
        "Sources/Canvas/*.cpp",
        "Sources/DOM/*.cpp",
        "Sources/Events/*.cpp",
        "Sources/Host/*.cpp",
        "Sources/Render/*.cpp",
        # The QuickJS backend's parts built with the runtime: Sources/Engine/Convert.h's definitions (over the
        # generated bindings) and the built-ins QuickJS lacks (Intl, over the host).
        "Sources/Engine/QuickJS/Bindings/*.cpp",
        "Sources/Engine/QuickJS/Intl/*.cpp",
    ]) + ["Generated/Bindings.cpp", "Generated/QuickJSBindings.cpp", "Generated/ValueAPIBindings.cpp"],
    hdrs = glob([
        "Sources/Animation/*.h",
        "Sources/Canvas/*.h",
        "Sources/DOM/*.h",
        "Sources/Events/*.h",
        "Sources/Host/*.h",
        "Sources/Render/*.h",
        "Sources/Engine/QuickJS/Intl/*.h",
    ]) + ["Generated/Bindings.h", "Generated/QuickJSBindings.h", "Generated/ValueAPIBindings.h"],
    # The supported CSS properties (IDL/generate-css-properties.py), included by StyleDeclaration.cpp.
    # Profile 1's tables (IDL/generate-profile-tables.py), included by Profile.cpp.
    textual_hdrs = ["Sources/DOM/CSSProperties.inc", "Sources/Host/ProfileTables.inc"],
    includes = ["."],
    copts = WR_COPTS,
    deps = [
        ":WidgetRuntimeQuickJS",
        ":WidgetRuntimeSupport",
        "//third-party/gumbo",
        # Selectors parse with litehtml's CSS Syntax tokenizer (Sources/DOM/Selectors.cpp), the policy layer's.
        "//third-party/twidget:litehtml_fork",
        # The CPU quota and the main-thread window (Sources/Host/EventLoop.cpp).
        "//third-party/widget-sandbox:CpuBudget",
        "//third-party/widget-sandbox:GesturePolicy",
        "//third-party/widget-sandbox:SdkPolicy",
    ],
    # The system ICU's public part only (Sources/Host/ICU.h): URL's IDNA, case mapping, the bidi classes.
    linkopts = ["-licucore"],
    visibility = ["//visibility:public"],
)

# The layer-tree codec (the Enhanced Security extension's M3): its own target, a few seconds, apart from
# WidgetRuntimeTests' minutes.
cc_test(
    name = "WidgetRuntimeCodecTests",
    srcs = [
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/LayerTreeCodecLimitsTests.cpp",
        "Tests/LayerTreeCodecTests.cpp",
        "Tests/TreeEquality.h",
    ],
    copts = WR_COPTS,
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# One binary, three targets (Tests/wr_test.h's categories): the default cases here, sharded; the cases that compare run
# times alone (:WidgetRuntimeTimingTests), as tests beside them skew the times; the random-edit oracle
# (:WidgetRuntimeRandomEditsTests), about 1,200 s of CPU in 8 slices, sharded.
WIDGET_RUNTIME_TEST_DATA = [
    "//third-party/widget-sandbox:PaintPolicyFixture",
    "//third-party/widget-sandbox:ProfileJSON",
    "//third-party/widget-sandbox:VersionJSON",
]

WIDGET_RUNTIME_TEST_ENV = {
    "WR_PAINT_POLICY_JSON": "$(location //third-party/widget-sandbox:PaintPolicyFixture)",
    "WR_PROFILE_JSON": "$(location //third-party/widget-sandbox:ProfileJSON)",
    "WR_VERSION_JSON": "$(location //third-party/widget-sandbox:VersionJSON)",
}

cc_test(
    name = "WidgetRuntimeTests",
    # The default cases: about 260 s of CPU, over 8 shards.
    size = "large",
    shard_count = 8,
    srcs = glob(["Tests/*Tests.cpp"], exclude = [
        "Tests/MeasurementTests.cpp",
        "Tests/BuilderHtml5libTests.cpp",
        "Tests/CorpusBootTests.cpp",
        "Tests/RenderCorpusTests.cpp",
        "Tests/CorpusGoldenTests.cpp",
        "Tests/CorpusIncrementalTests.cpp",
        "Tests/NoIOScanTests.cpp",
        "Tests/NoWorkUnitsScanTests.cpp",
        "Tests/URLDataTests.cpp",
        "Tests/IntlCasesTests.cpp",
        "Tests/BidiTests.cpp",
        "Tests/LayerTreeCodecLimitsTests.cpp",
        "Tests/LayerTreeCodecTests.cpp",
        "Tests/CorpusCodecTests.cpp",
        "Tests/CodecFuzzTests.cpp",
    ]) + [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/IncrementalEdits.cpp",
        "Tests/IncrementalEdits.h",
        "Tests/LayerChurn.cpp",
        "Tests/LayerChurn.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
        "Tests/WPT/WPTSupport.cpp",
        "Tests/WPT/WPTSupport.h",
    ],
    copts = WR_COPTS,
    # Profile 1's definition, for ProfileTablesTests; the release's versions, for VersionTests; the heavy-box fixture,
    # for PaintPolicyTests.
    data = WIDGET_RUNTIME_TEST_DATA,
    env = WIDGET_RUNTIME_TEST_ENV | {"WR_TEST_CATEGORY": "default"},
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
        # WidgetContainerTests lays fixtures out through litehtml_test::TestContainer as the metrics' oracle.
        "//third-party/twidget:litehtml_test_container",
    ],
)

# The cases that compare run times (WR_TEST_IN(timing, …)): alone, as tests running beside them skew the times.
sh_test(
    name = "WidgetRuntimeTimingTests",
    size = "medium",
    srcs = ["Tests/RunCategory.sh"],
    args = ["$(location :WidgetRuntimeTests)"],
    data = [":WidgetRuntimeTests"] + WIDGET_RUNTIME_TEST_DATA,
    env = WIDGET_RUNTIME_TEST_ENV | {"WR_TEST_CATEGORY": "timing"},
    tags = ["exclusive"],
)

# The random-edit oracle (testRandomEditsMatchARebuild0…7, WR_TEST_IN(randomEdits, …)): each slice a group in 8,
# one slice a shard.
sh_test(
    name = "WidgetRuntimeRandomEditsTests",
    size = "large",
    srcs = ["Tests/RunCategory.sh"],
    args = ["$(location :WidgetRuntimeTests)"],
    data = [":WidgetRuntimeTests"] + WIDGET_RUNTIME_TEST_DATA,
    env = WIDGET_RUNTIME_TEST_ENV | {"WR_TEST_CATEGORY": "randomEdits"},
    shard_count = 8,
)

# The suite's third build (M2): the default cases again with the value-API glue on QuickJS (Runtime::Options::glue,
# WR_TEST_GLUE): the interfaces made by the neutral materializer from the glue every engine can run, so a case that
# fails on JSC and passes here is the JSC backend's.
sh_test(
    name = "WidgetRuntimeValueAPITests",
    size = "large",
    srcs = ["Tests/RunCategory.sh"],
    args = ["$(location :WidgetRuntimeTests)"],
    data = [":WidgetRuntimeTests"] + WIDGET_RUNTIME_TEST_DATA,
    env = WIDGET_RUNTIME_TEST_ENV | {"WR_TEST_GLUE": "valueapi"},
    shard_count = 8,
)

# The suite on JSC (M2 Task 4): the default cases with WR_TEST_ENGINE=jsc (the value-API glue, the JSC backend). A case
# QuickJS alone can run is WR_QUICKJS_ONLY, and every difference is listed in Tests/JSC/Expectations.md.
sh_test(
    name = "WidgetRuntimeJSCSuiteTests",
    size = "large",
    srcs = ["Tests/RunCategory.sh"],
    args = ["$(location :WidgetRuntimeTests)"],
    data = [":WidgetRuntimeTests"] + WIDGET_RUNTIME_TEST_DATA,
    env = WIDGET_RUNTIME_TEST_ENV | {
        "WR_TEST_CATEGORY": "default",
        "WR_TEST_ENGINE": "jsc",
    },
    shard_count = 8,
    target_compatible_with = select({
        ":wr_engine_jsc": [],
        "//conditions:default": ["@platforms//:incompatible"],
    }),
)

# The generated glue's own tests through the value-API glue (the test IDL's ValueAPITestBindings).
sh_test(
    name = "WidgetRuntimeValueAPIBindingTests",
    size = "small",
    srcs = ["Tests/RunCategory.sh"],
    args = ["$(location :WidgetRuntimeBindingTests)"],
    data = [":WidgetRuntimeBindingTests"],
    env = {"WR_TEST_GLUE": "valueapi"},
)

# The generated glue's own tests on JSC (the value-API glue, M2 Task 4).
sh_test(
    name = "WidgetRuntimeJSCBindingTests",
    size = "small",
    srcs = ["Tests/RunCategory.sh"],
    args = ["$(location :WidgetRuntimeBindingTests)"],
    data = [":WidgetRuntimeBindingTests"],
    env = {"WR_TEST_ENGINE": "jsc"},
    target_compatible_with = select({
        ":wr_engine_jsc": [],
        "//conditions:default": ["@platforms//:incompatible"],
    }),
)

# The QuickJS backend's own tests (the engine layer, docs/superpowers/specs/2026-11-16-message-widgets-replaceable-js-engine-design.md):
# with the generated glue's (WidgetRuntimeBindingTests), the only tests that may reach QuickJS directly.
cc_test(
    name = "WidgetRuntimeQuickJSTests",
    # The QuickJS backend's Intl (Sources/Engine/QuickJS/Intl/) runs on HostEnv; the generated glue's own tests are
    # WidgetRuntimeBindingTests.
    srcs = glob(["Tests/QuickJS/*Tests.cpp"], exclude = ["Tests/QuickJS/BindingTests.cpp"]) + [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/MaterializerDescribe.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
    ],
    copts = WR_COPTS,
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# The JSC backend's tests (M2): the value API's and the engine layer's cases on JSC (WR_TEST_ENGINE), and the backend's
# own (Tests/JSC/), the only tests that may reach JSC directly.
cc_test(
    name = "WidgetRuntimeJSCTests",
    srcs = glob(["Tests/JSC/*Tests.cpp"]) + [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/EngineWithoutDOMTests.cpp",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/MaterializerDescribe.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/ValueAPITests.cpp",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
    ],
    copts = WR_COPTS,
    env = {"WR_TEST_ENGINE": "jsc"},
    target_compatible_with = select({
        ":wr_engine_jsc": [],
        "//conditions:default": ["@platforms//:incompatible"],
    }),
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeJSC",
        ":WidgetRuntimeTestSupport",
    ],
)

# The headless WPT runner (M1b plan, Task 17): the vendored testharness pages, booted on a virtual clock and compared
# with wpt-expectations.txt, which only ratchets up. Its own main (flags in Tests/WPT/WPTRunner.cpp), so it lists the
# harness sources instead of :WidgetRuntimeTestSupport (whose TestMain has a main too).
cc_test(
    name = "WidgetRuntimeWPTTests",
    size = "large",
    srcs = glob(["Tests/WPT/*.cpp", "Tests/WPT/*.h"]) + [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/JSHarness.cpp",
        "Tests/JSHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
        "Tests/wr_test.h",
    ],
    copts = WR_COPTS,
    data = [
        "Tests/WPT/wpt-report.js",
        "wpt-expectations.txt",
        "wpt-expectations-jsc.txt",
        "wpt-skip.txt",
        "//third-party/wpt:LICENSE.md",
        "//third-party/wpt:TestFiles",
    ],
    env = {
        "WR_WPT_EXPECTATIONS": "$(rootpath wpt-expectations.txt)",
        "WR_WPT_LICENSE": "$(rootpath //third-party/wpt:LICENSE.md)",
        "WR_WPT_REPORT_SHIM": "$(rootpath Tests/WPT/wpt-report.js)",
        "WR_WPT_SKIP": "$(rootpath wpt-skip.txt)",
    },
    deps = [":WidgetRuntime"],
)

# WPT on JSC (M2 Task 4): the same pages against wpt-expectations-jsc.txt, which ratchets apart.
sh_test(
    name = "WidgetRuntimeJSCWPTTests",
    size = "large",
    srcs = ["Tests/RunCategory.sh"],
    args = ["$(location :WidgetRuntimeWPTTests)"],
    data = [
        ":WidgetRuntimeWPTTests",
        "Tests/WPT/wpt-report.js",
        "wpt-expectations-jsc.txt",
        "wpt-skip.txt",
        "//third-party/wpt:LICENSE.md",
        "//third-party/wpt:TestFiles",
    ],
    env = {
        "WR_TEST_ENGINE": "jsc",
        "WR_WPT_EXPECTATIONS": "$(rootpath wpt-expectations-jsc.txt)",
        "WR_WPT_LICENSE": "$(rootpath //third-party/wpt:LICENSE.md)",
        "WR_WPT_REPORT_SHIM": "$(rootpath Tests/WPT/wpt-report.js)",
        "WR_WPT_SKIP": "$(rootpath wpt-skip.txt)",
    },
    target_compatible_with = select({
        ":wr_engine_jsc": [],
        "//conditions:default": ["@platforms//:incompatible"],
    }),
)

# html5lib's tree-construction suite through our DOM builder (M1b Task 15): the parsing coverage of spec 9.3.
cc_test(
    name = "WidgetRuntimeBuilderHtml5libTests",
    srcs = [
        "Tests/BuilderHtml5libTests.cpp",
        "Tests/Html5libDump.cpp",
        "Tests/Html5libDump.h",
    ],
    args = [
        "$(location Tests/builder-html5lib-expected-failures.txt)",
        "$(locations //third-party/gumbo:Html5libTreeConstruction)",
    ],
    copts = WR_COPTS,
    data = [
        "Tests/builder-html5lib-expected-failures.txt",
        "//third-party/gumbo:Html5libTreeConstruction",
    ],
    deps = [
        ":WidgetRuntime",
        "//third-party/gumbo:html5lib_dat",
    ],
)

cc_test(
    name = "WidgetRuntimeMeasurementTests",
    srcs = [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/MeasurementTests.cpp",
    ],
    copts = WR_COPTS,
    data = ["//third-party/widget-sandbox:CorpusFiles"],
    env = {"WR_CORPUS_FILES": "$(locations //third-party/widget-sandbox:CorpusFiles)"},
    tags = ["manual"],
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# WPT's URL data (V5b plan, Task 5): every urltestdata.json and toascii.json case through URL, against
# Tests/url-data-expected-failures.txt, which only shrinks.
cc_test(
    name = "WidgetRuntimeURLDataTests",
    srcs = [
        "Tests/URLDataTests.cpp",
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
    ],
    copts = WR_COPTS,
    data = ["//third-party/wpt:URLData", "Tests/url-data-expected-failures.txt"],
    env = {"WR_URL_DATA": "$(locations //third-party/wpt:URLData) $(location Tests/url-data-expected-failures.txt)"},
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# UAX #9 (Sources/Render/Bidi.cpp) against a sample of Unicode's BidiCharacterTest.txt; the whole file through
# --test_env=WR_BIDI_CHARACTER_TEST=<path> (Tests/BidiTests.cpp).
cc_test(
    name = "WidgetRuntimeBidiTests",
    srcs = ["Tests/BidiTests.cpp"],
    copts = WR_COPTS,
    data = ["Tests/bidi-character-test-sample.txt"],
    env = {"WR_BIDI_CHARACTER_TEST": "$(rootpath Tests/bidi-character-test-sample.txt)"},
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# widget-sandbox v0.1.1's Intl fixture as a protocol check (Tests/IntlCasesTests.cpp): every case as a widget makes it,
# over a host answering only the fixture's own requests.
cc_test(
    name = "WidgetRuntimeIntlCasesTests",
    srcs = [
        "Tests/IntlCasesTests.cpp",
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
    ],
    copts = WR_COPTS,
    data = ["//third-party/widget-sandbox:IntlCases", ":IntlCasesSupport"],
    env = {"WR_INTL_CASES": "$(location //third-party/widget-sandbox:IntlCases) $(locations :IntlCasesSupport)"},
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# The Intl cases' mapping and drift list, for the host test above and WidgetRuntimeIOS's WRIntlCasesTests.swift.
filegroup(
    name = "IntlCasesSupport",
    testonly = True,
    srcs = ["Tests/IntlCases.js", "Tests/intl-cases-expected-failures.txt"],
    visibility = ["//submodules/TelegramUI/Components/MessageWidget:__subpackages__"],
)

# The headless corpus boot (M1b plan, Task 18): every non-attack corpus document booted on a virtual clock, its
# units, memory and failures by missing global or member; and the Window's cost on the DOM context. Manual, -c opt.
cc_test(
    name = "WidgetRuntimeCorpusBootTests",
    srcs = [
        "Tests/CorpusBootTests.cpp",
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
    ],
    copts = WR_COPTS,
    data = ["//third-party/widget-sandbox:CorpusFiles"],
    env = {"WR_CORPUS_FILES": "$(locations //third-party/widget-sandbox:CorpusFiles)"},
    tags = ["manual"],
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# The engines side by side (spec D12's numbers): the same scripts on QuickJS and JSC in one process. Manual, -c opt.
cc_test(
    name = "WidgetRuntimeEngineBenchTests",
    srcs = [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/EngineBenchTests.cpp",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
    ],
    copts = WR_COPTS,
    tags = ["manual"],
    target_compatible_with = select({
        ":wr_engine_jsc": [],
        "//conditions:default": ["@platforms//:incompatible"],
    }),
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# The corpus and attack gates (M1c plan, Task 11): every corpus document booted with a render tree, run, flushed and
# held to build-path and mirror parity; every attack document loads nothing. The whole corpus, so it is large.
cc_test(
    name = "WidgetRuntimeRenderCorpusTests",
    size = "large",
    srcs = [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/RenderCorpusTests.cpp",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
    ],
    copts = WR_COPTS,
    data = ["//third-party/widget-sandbox:CorpusFiles"],
    env = {"WR_CORPUS_FILES": "$(locations //third-party/widget-sandbox:CorpusFiles)"},
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# The corpus goldens (spec section 9 item 2): every non-attack corpus document's results in deterministic mode, compared
# with Tests/CorpusGoldens/. `WR_GOLDENS_UPDATE=1 bazel run` this target to record them (the header of the source).
cc_test(
    name = "WidgetRuntimeCorpusGoldenTests",
    size = "large",
    srcs = [
        "Tests/CorpusGoldenTests.cpp",
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
    ],
    copts = WR_COPTS,
    data = ["//third-party/widget-sandbox:CorpusFiles"] + glob(["Tests/CorpusGoldens/**"], allow_empty = True),
    env = {"WR_CORPUS_FILES": "$(locations //third-party/widget-sandbox:CorpusFiles)"},
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# Every corpus document and client fixture runs incrementally: one build, at the boot, and no inconsistency.
cc_test(
    name = "WidgetRuntimeCorpusIncrementalTests",
    size = "large",
    srcs = [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/LayerChurn.cpp",
        "Tests/LayerChurn.h",
        "Tests/CorpusIncrementalTests.cpp",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
    ],
    copts = WR_COPTS,
    data = [
        "//third-party/widget-sandbox:CorpusFiles",
        "//submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures",
    ],
    env = {
        "WR_CORPUS_FILES": "$(locations //third-party/widget-sandbox:CorpusFiles)",
        "WR_FIXTURES": "$(locations //submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures)",
    },
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# Every corpus document's and client fixture's publishes round-trip through the layer-tree codec.
cc_test(
    name = "WidgetRuntimeCorpusCodecTests",
    size = "large",
    srcs = [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/TreeEquality.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
        "Tests/CorpusCodecTests.cpp",
    ],
    copts = WR_COPTS,
    data = [
        "//third-party/widget-sandbox:CorpusFiles",
        "//submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures",
    ],
    env = {
        "WR_CORPUS_FILES": "$(locations //third-party/widget-sandbox:CorpusFiles)",
        "WR_FIXTURES": "$(locations //submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures)",
    },
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# The layer-tree decoder, fuzzed: run it with the sanitizer flags its source's header gives.
cc_test(
    name = "WidgetRuntimeCodecFuzzTests",
    size = "large",
    srcs = [
        "Tests/DOMHarness.cpp",
        "Tests/DOMHarness.h",
        "Tests/FakeRenderHost.cpp",
        "Tests/FakeRenderHost.h",
        "Tests/HostHarness.cpp",
        "Tests/HostHarness.h",
        "Tests/RenderHarness.cpp",
        "Tests/RenderHarness.h",
        "Tests/TreeEquality.h",
        "Tests/VirtualTime.cpp",
        "Tests/VirtualTime.h",
        "Tests/CodecFuzzTests.cpp",
    ],
    copts = WR_COPTS,
    data = [
        "//third-party/widget-sandbox:CorpusFiles",
        "//submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures",
    ],
    env = {
        "WR_CORPUS_FILES": "$(locations //third-party/widget-sandbox:CorpusFiles)",
        "WR_FIXTURES": "$(locations //submodules/TelegramUI/Components/MessageWidget/Fixtures:WidgetFixtures)",
    },
    deps = [
        ":WidgetRuntime",
        ":WidgetRuntimeTestSupport",
    ],
)

# Nothing in the runtime may open a URL, a file or a socket (spec hard rules): the sources compiled into :WidgetRuntime,
# scanned with comments and strings stripped.
filegroup(
    name = "ScanSources",
    testonly = True,
    srcs = glob([
        "Sources/**/*.cpp",
        "Sources/**/*.h",
    ]) + [
        "Generated/Bindings.cpp",
        "Generated/Bindings.h",
        "Generated/QuickJSBindings.cpp",
        "Generated/QuickJSBindings.h",
        "//third-party/gumbo:ScanSources",
        "//third-party/quickjs-ng:ScanSources",
        "//third-party/twidget:ScanSources",
    ],
)

cc_test(
    name = "WidgetRuntimeNoIOScanTests",
    srcs = [
        "Tests/NoIOScanTests.cpp",
        "Tests/SourceScan.h",
        "Tests/TestMain.cpp",
        "Tests/wr_test.h",
    ],
    copts = WR_COPTS,
    data = [":ScanSources"],
    env = {"WR_SCAN_FILES": "$(locations :ScanSources)"},
    includes = ["."],
)

# No work units in the runtime, its iOS glue or quickjs-ng (the CPU-clock limits plan, Task 7):
# `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/MessageWidget/WidgetRuntime:WidgetRuntimeNoWorkUnitsScanTests`.
filegroup(
    name = "WorkScanSources",
    testonly = True,
    srcs = glob([
        "Sources/**/*.cpp",
        "Sources/**/*.h",
    ]) + [
        "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeIOS:ScanSources",
        "//third-party/quickjs-ng:ScanSources",
    ],
)

cc_test(
    name = "WidgetRuntimeNoWorkUnitsScanTests",
    srcs = [
        "Tests/NoWorkUnitsScanTests.cpp",
        "Tests/SourceScan.h",
        "Tests/TestMain.cpp",
        "Tests/wr_test.h",
    ],
    copts = WR_COPTS,
    data = [":WorkScanSources"],
    env = {"WR_SCAN_FILES": "$(locations :WorkScanSources)"},
    includes = ["."],
)
