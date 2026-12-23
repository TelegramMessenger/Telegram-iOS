load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# What a message widget's core trades with its instance (tasks, the setup, the snapshot, the theme, the message's context
# and state, storage, bridge calls, a press): Foundation and CoreGraphics only, so the runtime extension's protocol can
# carry them and its host test builds on macOS. Part of WidgetRuntimeFramework (Telegram/BUILD).
swift_library(
    name = "WidgetCoreValues",
    module_name = "WidgetCoreValues",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    visibility = ["//visibility:public"],
)
