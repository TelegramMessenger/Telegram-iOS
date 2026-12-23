load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Chat list v2's pure rules (docs/superpowers/specs/2026-11-18-chat-list-v2-design.md): no UI, Foundation only.
swift_library(
    name = "ChatListV2Model",
    module_name = "ChatListV2Model",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) test: the module needs nothing but Foundation.
# Run with `./build-input/bazel-9.2.0-darwin-arm64 test //submodules/TelegramUI/Components/ChatList/ChatListV2Model:ChatListV2ModelTests`.
swift_test(
    name = "ChatListV2ModelTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":ChatListV2Model",
    ],
)
