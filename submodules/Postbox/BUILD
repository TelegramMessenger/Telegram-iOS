load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

# Packages allowed to depend on Postbox. This list only shrinks: when a refactor wave frees a
# package, remove it here in the same commit (CLAUDE.md, "Postbox -> TelegramEngine refactor").
package_group(
    name = "clients",
    packages = [
        "//Telegram",
        "//Telegram/NotificationService",
        "//submodules/AccountContext",
        "//submodules/AvatarNode",
        "//submodules/ChatListUI",
        "//submodules/ChatPresentationInterfaceState",
        "//submodules/DirectMediaImageCache",
        "//submodules/FeaturedStickersScreen",
        "//submodules/FetchManagerImpl",
        "//submodules/GalleryUI",
        "//submodules/LegacyMediaPickerUI",
        "//submodules/MediaPlayer",
        "//submodules/PassportUI",
        "//submodules/PhotoResources",
        "//submodules/PremiumUI",
        "//submodules/ShareItems",
        "//submodules/StatisticsUI",
        "//submodules/StickerResources",
        "//submodules/TelegramAnimatedStickerNode",
        "//submodules/TelegramCallsUI",
        "//submodules/TelegramCore",
        "//submodules/TelegramPermissionsUI",
        "//submodules/TelegramPresentationData",
        "//submodules/TelegramUI",
        "//submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode",
        "//submodules/TelegramUI/Components/Chat/ChatRecentActionsController",
        "//submodules/TelegramUI/Components/ChatEntityKeyboardInputNode",
        "//submodules/TelegramUI/Components/EmojiStatusComponent",
        "//submodules/TelegramUI/Components/EmojiTextAttachmentView",
        "//submodules/TelegramUI/Components/EntityKeyboard",
        "//submodules/TelegramUI/Components/MediaEditor",
        "//submodules/TelegramUI/Components/MediaEditorScreen",
        "//submodules/TelegramUI/Components/Resources/FetchVideoMediaResource",
        "//submodules/TelegramUI/Components/StickerPickerScreen",
        "//submodules/TelegramUI/Components/Stories/StoryContainerScreen",
        "//submodules/TelegramUI/Components/TelegramAccountAuxiliaryMethods",
        "//submodules/TelegramUniversalVideoContent",
        "//submodules/TemporaryCachedPeerDataManager",
    ],
)

# Packages whose remaining Postbox dependency is test targets only.
package_group(
    name = "test_clients",
    packages = [
        "//Tests/ComposerHarness",
        "//submodules/TelegramCoreRust",
        "//submodules/TelegramStringFormatting",
        "//submodules/TelegramUI/Components/Chat/ChatMessageItemCommon",
        "//submodules/TelegramUI/Components/Chat/ChatRichTextEditorComposer",
        "//submodules/TelegramUI/Components/Chat/EditableTokenListNode",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode",
        "//submodules/TelegramUI/Components/RichTextEditorMessageConversion",
        "//submodules/TextFormat",
    ],
)

swift_library(
    name = "Postbox",
    module_name = "Postbox",
    # Sources/**/SwiftPMGenerated holds the SwiftPM copy of the Lean index's Swift bindings
    # (TelegramCore/SyncCore/generate-swiftpm.sh); Bazel uses the copy it generates itself.
    srcs = glob(
        ["Sources/**/*.swift"],
        exclude = ["Sources/**/SwiftPMGenerated/**"],
    ) + ["//submodules/TelegramCore/SyncCore:SyncIndexBindingsSwift"],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/TelegramCore/SyncCore:LeanSyncCoreC",
        "//submodules/Crc32:Crc32",
    	"//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
    	"//submodules/sqlcipher:sqlcipher",
        "//submodules/MurMurHash32:MurMurHash32",
        "//submodules/StringTransliteration:StringTransliteration",
        "//submodules/ManagedFile:ManagedFile",
        "//submodules/Utils/RangeSet:RangeSet",
        "//submodules/CryptoUtils",
        "//submodules/Utils/DarwinDirStat",
    ],
    visibility = [
        ":clients",
        ":test_clients",
    ],
)

swift_library(
    name = "PostboxTestsLib",
    testonly = True,
    # The model's bindings (`syncModel…`): ProvedIndexTrustedRowsTests reads Postbox's tables as the model's store.
    srcs = glob([
        "Tests/**/*.swift",
    ]) + ["//submodules/TelegramCore/SyncCore:SyncModelBindingsSwift"],
    deps = [
        ":Postbox",
        "//submodules/TelegramCore/SyncCore:LeanSyncCoreC",
        "//submodules/TelegramCore/SyncCore:LeanSyncModelC",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/sqlcipher:sqlcipher",
    ],
)

ios_test_runner(
    name = "PostboxTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

# About 240 s alone, so the default 300 s cut it off beside another test run (2026-12-08): long (900 s).
ios_unit_test(
    name = "PostboxTests",
    timeout = "long",
    minimum_os_version = "15.0",
    runner = ":PostboxTestRunner",
    deps = [
        ":PostboxTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# The benchmarks (`POSTBOX_BENCHMARK=1`): skipped in PostboxTests, run here, built release for numbers that mean
# something (`Make.py test --testConfiguration release_sim_arm64 --target //submodules/Postbox:PostboxBenchmarks`).
ios_unit_test(
    name = "PostboxBenchmarks",
    timeout = "eternal",
    minimum_os_version = "15.0",
    runner = ":PostboxTestRunner",
    env = {
        "POSTBOX_BENCHMARK": "1",
    },
    tags = [
        "manual",
    ],
    deps = [
        ":PostboxTestsLib",
    ],
)
