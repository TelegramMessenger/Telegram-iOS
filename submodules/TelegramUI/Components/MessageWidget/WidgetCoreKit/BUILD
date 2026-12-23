load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# A message widget's core (MessageWidgetCore: its WRSession, the drain, the wakes, the bridge's parsing), its tile drawer
# and the pool it runs on: UIKit-free, linked by the app (MessageWidget, in process) and the runtime extension
# (WidgetRuntimeExtensionLib), one copy in WidgetRuntimeFramework (Telegram/BUILD).
swift_library(
    name = "WidgetCoreKit",
    module_name = "WidgetCoreKit",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = [
        "//submodules/TelegramUI/Components/MessageWidget/WidgetCoreValues",
        "//submodules/TelegramUI/Components/MessageWidget/MessageWidgetRendering",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeIOS",
        "//third-party/widget-sandbox:WidgetSandboxIntl",
    ],
    visibility = ["//visibility:public"],
)
