load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Video message v2: a message's dual round video layout between TelegramCore and `DualRoundVideoModel`. The model knows
# no TelegramCore; this maps the server's display metadata (`TelegramMediaVideoDisplayMetadata`, layer 239) to its
# events and back, for the sender, the chat, the chat list and the floating player alike; and the picture such a
# message shows before its video plays (the sender's drawn start, or the server's thumbnails of the whole frame, cut).
swift_library(
    name = "DualRoundVideoMessageData",
    module_name = "DualRoundVideoMessageData",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/Display",
        "//submodules/FastBlur",
        "//submodules/TinyThumbnail",
        "//submodules/MediaResources",
        "//submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel",
    ],
    visibility = [
        "//visibility:public",
    ],
)
