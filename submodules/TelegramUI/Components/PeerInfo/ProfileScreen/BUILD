load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_application", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")
load("@rules_shell//shell:sh_binary.bzl", "sh_binary")
load(
    "@build_bazel_rules_apple//apple:resources.bzl",
    "apple_resource_bundle",
)
load("//build-system/bazel-utils:plist_fragment.bzl",
    "plist_fragment",
)

filegroup(
    name = "ProfileScreenMetalResources",
    srcs = glob([
        "MetalResources/**/*.metal",
    ]),
    visibility = ["//visibility:public"],
)

plist_fragment(
    name = "ProfileScreenBundleInfoPlist",
    extension = "plist",
    template =
    """
    <key>CFBundleIdentifier</key>
    <string>org.telegram.ProfileScreen</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleName</key>
    <string>ProfileScreen</string>
    """
)

apple_resource_bundle(
    name = "ProfileScreenBundle",
    infoplists = [
        ":ProfileScreenBundleInfoPlist",
    ],
    resources = [
        ":ProfileScreenMetalResources",
    ],
)

swift_library(
    name = "ProfileScreen",
    module_name = "ProfileScreen",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    data = [
        ":ProfileScreenBundle",
    ],
    deps = [
        "//submodules/AccountContext",
        "//submodules/AccountUtils",
        "//submodules/TelegramUI/Components/Chat/ChatSecurityAlertOverlay",
        "//submodules/CallListUI",
        "//submodules/ContactListUI",
        "//submodules/PassportUI",
        "//submodules/PasswordSetupUI",
        "//submodules/InstantPageCache",
        "//submodules/TelegramUI/Components/Settings/SettingsModel",
        "//submodules/TelegramUI/Components/MessageWidget/MessageWidget",
        "//submodules/TelegramUI/Components/MessageWidget/MessageWidgetStorage",
        "//submodules/TelegramUI/Components/Chat/ChatMessageWidgetBubbleContentNode",
        "//submodules/SolidRoundedButtonNode",
        "//submodules/AppBundle",
        "//submodules/AttachmentUI",
        "//submodules/Markdown",
        "//submodules/StatisticsUI",
        "//submodules/SettingsUI",
        "//submodules/TelegramUI/Components/PeerInfo/VerifyAlertController",
        "//submodules/TelegramUI/Components/ButtonComponent",
        "//submodules/WebUI",
        "//submodules/TelegramUI/Components/AgentConnectScreen",
        "//submodules/AsyncDisplayKit",
        "//submodules/AvatarNode",
        "//submodules/CalendarMessageScreen",
        "//submodules/ChatInterfaceState",
        "//submodules/ChatPresentationInterfaceState",
        "//submodules/ComponentFlow",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/Components/MultilineTextWithEntitiesComponent",
        "//submodules/Components/ViewControllerComponent",
        "//submodules/ContextUI",
        "//submodules/Display",
        "//submodules/EncryptionKeyVisualization",
        "//submodules/GalleryData",
        "//submodules/HashtagSearchUI",
        "//submodules/ImageBlur",
        "//submodules/LegacyMediaPickerUI",
        "//submodules/ListMessageItem",
        "//submodules/ManagedAnimationNode",
        "//submodules/MediaPickerUI",
        "//submodules/MediaResources",
        "//submodules/MetalEngine",
        "//submodules/OpenInExternalAppUI",
        "//submodules/OverlayStatusController",
        "//submodules/Pasteboard",
        "//submodules/PeerInfoUI",
        "//submodules/TelegramUI/Components/ForumCreateTopicScreen",
        "//submodules/StickerPackPreviewUI",
        "//submodules/TelegramUI/Components/Settings/PeerNameColorScreen",
        "//submodules/InviteLinksUI",
        "//submodules/TelegramUI/Components/Settings/BoostLevelIconComponent",
        "//submodules/TelegramUI/Components/Settings/PeerNameColorItem",
        "//submodules/TelegramUI/Components/ShareWithPeersScreen",
        "//submodules/TelegramUI/Components/NotificationExceptionsScreen",
        "//submodules/PeerInfoUI/CreateExternalMediaStreamScreen",
        "//submodules/TelegramCallsUI",
        "//submodules/ItemListPeerItem",
        "//submodules/ItemListUI",
        "//submodules/PhoneNumberFormat",
        "//submodules/PremiumUI",
        "//submodules/PresentationDataUtils",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/SearchUI",
        "//submodules/SearchBarNode",
        "//submodules/TelegramCore",
        "//submodules/TelegramIntents",
        "//submodules/TelegramNotices",
        "//submodules/TelegramPresentationData",
        "//submodules/TelegramStringFormatting",
        "//submodules/TelegramUI/Components/AlertComponent",
        "//submodules/TelegramUI/Components/AvatarComponent",
        "//submodules/TelegramUI/Components/Chat/ChatHistorySearchContainerNode",
        "//submodules/TelegramUI/Components/Chat/ChatRichTextEditorComposer",
        "//submodules/TelegramUI/Components/ChatControllerInteraction",
        "//submodules/TelegramUI/Components/ChatMediaEditorScreen",
        "//submodules/TelegramUI/Components/ChatScheduleTimeController",
        "//submodules/TelegramUI/Components/ChatTimerScreen",
        "//submodules/TelegramUI/Components/EdgeEffect",
        "//submodules/TelegramUI/Components/EmojiStatusComponent",
        "//submodules/TelegramUI/Components/Gifts/GiftViewScreen",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/TelegramUI/Components/LensTransition",
        "//submodules/TelegramUI/Components/LottieComponent",
        "//submodules/TelegramUI/Components/NavigationExpansionTransition",
        "//submodules/TelegramUI/Components/NotificationPeerExceptionController",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoChatPaneNode",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoChatListPaneNode",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoCommon",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoData",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoPanes",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoStoryGridScreen",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoRatingComponent",
        "//submodules/TelegramUI/Components/PeerInfo/PeerInfoVisualMediaPaneNode",
        "//submodules/TelegramUI/Components/PeerInfo/ProfileLevelInfoScreen",
        "//submodules/TelegramUI/Components/CoreList",
        "//submodules/TelegramUI/Components/PeerInfo/ProfileModel",
        "//submodules/TelegramUI/Components/PeerInfo/ProfileMotion",
        "//submodules/TelegramUI/Components/PeerInfo/ProfileMusicAnalysis",
        "//submodules/AudioFeatureExtraction",
        "//submodules/TelegramUI/Components/EmojiTextAttachmentView",
        "//submodules/Utils/LokiRng",
        "//submodules/TelegramUI/Components/MediaManager/PeerMessagesMediaPlaylist",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/TelegramUI/Components/TextProcessingScreen",
        "//submodules/TelegramUI/Components/Wallet/WalletSendScreen",
        "//submodules/TelegramUI/Components/Wallet/PeerWalletScreen",
        "//submodules/ChatListUI",
        "//submodules/LocationResources",
        "//submodules/LocationUI",
        "//submodules/TelegramUI/Components/Stories/StoryContainerScreen",
        "//submodules/TelegramUI/Components/Stories/AvatarStoryIndicatorComponent",
        "//submodules/PeerAvatarGalleryUI",
        "//submodules/TelegramUI/Components/PeerReportScreen",
        "//submodules/GalleryUI",
        "//submodules/TelegramUIPreferences",
        "//submodules/WallpaperBackgroundNode",
        "//submodules/TextFormat",
        "//submodules/TelegramUI/Components/TextFieldComponent",
        "//submodules/TelegramUI/Components/MediaEditor",
        "//submodules/TelegramUI/Components/MediaEditorScreen",
        "//submodules/TelegramUI/Components/CameraScreen",
        "//submodules/TelegramUI/Components/AvatarEditorScreen",
        "//submodules/MapResourceToAvatarSizes",
        "//submodules/RadialStatusNode",
        "//submodules/TelegramUI/Components/AlertComponent/AlertTransferHeaderComponent",
        "//submodules/TooltipUI",
        "//submodules/TranslateUI",
        "//submodules/UIKitRuntimeUtils",
        "//submodules/UndoUI",
        "//submodules/TelegramUI/Components/PeerManagement/OldChannelsController",
        "//submodules/TelegramUI/Components/PeerAllowedReactionsScreen",
        "//submodules/TelegramUI/Components/Settings/BirthdayPickerScreen",
        "//submodules/TelegramUI/Components/Settings/PeerSelectionScreen",
        "//submodules/UrlWhitelist",
        "//submodules/WalletContext",
        "//submodules/TelegramUI/Components/News/NewsFeedSupport",
        "//submodules/DeviceAccess",
        "//submodules/PhotoResources",
        "//submodules/TelegramUI/Components/PeerInfo/AccountPeerContextItem",
        "//submodules/TelegramUI/Components/NavigationBarNode",
        "//submodules/TelegramUI/Components/NavigationBarComponent",
        "//submodules/QrCode",
        "//submodules/TelegramUI/Components/EmojiStatusSelectionComponent",
        "//submodules/TelegramUI/Components/EntityKeyboard",
        "//submodules/LegacyComponents",
        "//submodules/SSignalKit/SSignalKit",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# The page's scroll facade on its own: ProfileScreen links AccountContext, which a test process cannot, so the test
# library compiles the facade's one file with its tests (it imports only UIKit, CoreList and ProfileModel).
swift_library(
    name = "ProfilePageScrollerTestsLib",
    testonly = True,
    srcs = [
        "Sources/ProfilePageScroller.swift",
        "Sources/ProfileMotionWriter.swift",
        "Sources/ProfileHeaderBake.swift",
        "Sources/PageCore/ProfilePageMotion.swift",
        "Sources/ProfilePhotoMaskPath.swift",
        "Sources/ProfileCardResampleCache.swift",
        "Sources/ProfileCardColorCache.swift",
    ] + glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        "//submodules/TelegramUI/Components/CoreList",
        "//submodules/TelegramUI/Components/PeerInfo/ProfileModel",
    ],
)

swift_library(
    name = "ProfilePageScrollerTestHostLib",
    testonly = True,
    srcs = [
        "TestHost/ProfilePageScrollerTestHost.swift",
    ],
    deps = [
        "//submodules/TelegramUI/Components/CoreList",
        "//submodules/TelegramUI/Components/PeerInfo/ProfileModel",
    ],
)

plist_fragment(
    name = "ProfilePageScrollerTestHostInfoPlist",
    extension = "plist",
    template = """
    <key>CFBundleIdentifier</key>
    <string>org.telegram.ProfilePageScrollerTestHost</string>
    <key>CFBundleName</key>
    <string>ProfilePageScrollerTestHost</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>UILaunchScreen</key>
    <dict/>
    """
)

ios_application(
    name = "ProfilePageScrollerTestHost",
    testonly = True,
    bundle_id = "org.telegram.ProfilePageScrollerTestHost",
    families = ["iphone"],
    minimum_os_version = "15.0",
    infoplists = [":ProfilePageScrollerTestHostInfoPlist"],
    deps = [
        "//Tests/Common:Main",
        ":ProfilePageScrollerTestHostLib",
    ],
)

# The reused test simulator would otherwise keep the previous host build, and with it the previous code under test.
sh_binary(
    name = "UninstallProfilePageScrollerTestHost",
    srcs = ["TestHost/uninstall_test_host.sh"],
)

ios_test_runner(
    name = "ProfilePageScrollerTestRunner",
    pre_action = ":UninstallProfilePageScrollerTestHost",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "ProfilePageScrollerTests",
    # A hosted test boots its simulator and launches the host: xctestrunner retries a stuck launch up to three times,
    # which the default 300 s cut short on a busy machine.
    timeout = "long",
    minimum_os_version = "15.0",
    # One reused simulator ("BAZEL_TEST_<device>_<os>") instead of a fresh one per run: a fresh one cost minutes per run
    # (a 60 s boot wait and stuck xcodebuild launches retried at 150 s each) for under a second of tests.
    env = {"REUSE_GLOBAL_SIMULATOR": "1"},
    runner = ":ProfilePageScrollerTestRunner",
    test_host = ":ProfilePageScrollerTestHost",
    deps = [
        ":ProfilePageScrollerTestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
