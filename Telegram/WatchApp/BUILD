# Committed snapshot of the tgwatch watch app (synced from the standalone tgwatch repo
# via tools/export-sources.sh). Built by //Telegram:TelegramWatchApp
# (apple_prebuilt_watchos_application) via xcodebuild. These files are the rule's tracked
# inputs, so the watch build re-runs only when the snapshot changes.
filegroup(
    name = "sources",
    srcs = glob(
        ["**"],
        exclude = [
            "**/.build/**",
            "**/.swiftpm/**",
            "**/xcuserdata/**",
            "**/DerivedData/**",
            "BUILD",
            ".gitignore",
        ],
    ),
    visibility = ["//Telegram:__pkg__"],
)

# Host (macOS) tests of the watch app's message model: //Tests/WatchAppModel:WatchAppModelTests. `allow_empty` keeps a
# file renamed by a sync from failing this package (and so :sources) to load; the test then fails to compile instead.
# TDShim's generated TDLib models (no TDLibFramework: only the JSON types and `TdQuery`) ...
filegroup(
    name = "TDShimModelSources",
    srcs = glob([
        "Packages/TDShim/Sources/TDShim/Generated/Models/*.swift",
        "Packages/TDShim/Sources/TDShim/Generated/Supporting/*.swift",
        "Packages/TDShim/Sources/TDShim/Generated/API/TdClient.swift",
    ], allow_empty = True),
    visibility = ["//Tests/WatchAppModel:__pkg__"],
)

# ... and the app's files that turn TDLib messages into chat-list previews and message rows.
filegroup(
    name = "MessageModelSources",
    srcs = glob([
        "tgwatch Watch App/Chats/AvatarVisual.swift",
        "tgwatch Watch App/Chats/CachedChat.swift",
        "tgwatch Watch App/Chats/ChatPreview.swift",
        "tgwatch Watch App/Messages/AudioVisual.swift",
        "tgwatch Watch App/Messages/DocumentVisual.swift",
        "tgwatch Watch App/Messages/LocationVisual.swift",
        "tgwatch Watch App/Messages/MessageFormatters.swift",
        "tgwatch Watch App/Messages/MessageRow.swift",
        "tgwatch Watch App/Messages/MessageWindow.swift",
        "tgwatch Watch App/Messages/PhotoVisual.swift",
        "tgwatch Watch App/Messages/PollVisual.swift",
        "tgwatch Watch App/Messages/ReplyFormatters.swift",
        "tgwatch Watch App/Messages/ReplyHeader.swift",
        "tgwatch Watch App/Messages/ServiceLineFormatter.swift",
        "tgwatch Watch App/Messages/VideoNoteVisual.swift",
        "tgwatch Watch App/Messages/VideoVisual.swift",
        "tgwatch Watch App/Messages/VoiceNoteVisual.swift",
        "tgwatch Watch App/Stickers/StickerRow.swift",
        "tgwatch Watch App/Stickers/StickerVisual.swift",
    ], allow_empty = True),
    visibility = ["//Tests/WatchAppModel:__pkg__"],
)
