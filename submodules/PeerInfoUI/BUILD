load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "PeerInfoUI",
    module_name = "PeerInfoUI",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/AccountContext:AccountContext",
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/TelegramUI/Components/Form/FormScreen:FormScreen",
        "//submodules/AlertUI:AlertUI",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/ItemListAvatarAndNameInfoItem:ItemListAvatarAndNameInfoItem",
        "//submodules/UndoUI:UndoUI",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/TemporaryCachedPeerDataManager:TemporaryCachedPeerDataManager",
        "//submodules/ItemListPeerItem:ItemListPeerItem",
        "//submodules/ItemListPeerActionItem:ItemListPeerActionItem",
        "//submodules/OverlayStatusController:OverlayStatusController",
        "//submodules/TelegramStringFormatting:TelegramStringFormatting",
        "//submodules/SearchUI:SearchUI",
        "//submodules/MergeLists:MergeLists",
        "//submodules/TextFormat:TextFormat",
        "//submodules/LegacyUI:LegacyUI",
        "//submodules/GalleryUI:GalleryUI",
        "//submodules/SearchBarNode:SearchBarNode",
        "//submodules/ContactsPeerItem:ContactsPeerItem",
        "//submodules/PasswordSetupUI:PasswordSetupUI",
        "//submodules/ActivityIndicator:ActivityIndicator",
        "//submodules/TelegramPermissionsUI:TelegramPermissionsUI",
        "//submodules/ProgressNavigationButtonNode:ProgressNavigationButtonNode",
        "//submodules/TelegramNotices:TelegramNotices",
        "//submodules/PhotoResources:PhotoResources",
        "//submodules/MediaResources:MediaResources",
        "//submodules/LocationResources:LocationResources",
        "//submodules/Geocoding:Geocoding",
        "//submodules/LegacyComponents:LegacyComponents",
        "//submodules/LocationUI:LocationUI",
        "//submodules/StickerResources:StickerResources",
        "//submodules/StickerPackPreviewUI:StickerPackPreviewUI",
        "//submodules/PeerAvatarGalleryUI:PeerAvatarGalleryUI",
        "//submodules/Emoji:Emoji",
        "//submodules/ItemListStickerPackItem:ItemListStickerPackItem",
        "//submodules/NotificationMuteSettingsUI:NotificationMuteSettingsUI",
        "//submodules/SinglePhoneInputNode:SinglePhoneInputNode",
        "//submodules/MapResourceToAvatarSizes:MapResourceToAvatarSizes",
        "//submodules/NotificationSoundSelectionUI:NotificationSoundSelectionUI",
        "//submodules/EncryptionKeyVisualization:EncryptionKeyVisualization",
        "//submodules/ItemListAddressItem:ItemListAddressItem",
        "//submodules/ContactListUI:ContactListUI",
        "//submodules/ContextUI:ContextUI",
        "//submodules/AppBundle:AppBundle",
        "//submodules/Markdown:Markdown",
        "//submodules/PhoneNumberFormat:PhoneNumberFormat",
        "//submodules/TelegramIntents:TelegramIntents",
        "//submodules/SolidRoundedButtonNode:SolidRoundedButtonNode",
        "//submodules/ChatListSearchItemHeader:ChatListSearchItemHeader",
        "//submodules/ChatListFilterSettingsHeaderItem:ChatListFilterSettingsHeaderItem",
        "//submodules/InviteLinksUI:InviteLinksUI",
        "//submodules/UIKitRuntimeUtils:UIKitRuntimeUtils",
        "//submodules/AnimatedStickerNode:AnimatedStickerNode",
        "//submodules/TelegramAnimatedStickerNode:TelegramAnimatedStickerNode",
        "//submodules/PremiumUI:PremiumUI",
        "//submodules/Components/ReactionImageComponent:ReactionImageComponent",
        "//submodules/Components/LottieAnimationComponent:LottieAnimationComponent",
        "//submodules/TelegramUI/Components/SendInviteLinkScreen",
        "//submodules/TelegramUI/Components/GroupStickerPackSetupController",
        "//submodules/TelegramUI/Components/PeerManagement/OwnershipTransferController",
        "//submodules/TelegramUI/Components/PeerManagement/OldChannelsController",
        "//submodules/TelegramUI/Components/PeerInfo/MessagePriceItem",
        "//submodules/TelegramUI/Components/AlertComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertTransferHeaderComponent",
        "//submodules/TelegramUI/Components/AvatarComponent",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/ComponentFlow",
        "//submodules/Components/ComponentDisplayAdapters",
        "//submodules/CounterControllerTitleView",
        "//submodules/TelegramUI/Components/ChatTimerScreen",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "PeerInfoUITestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":PeerInfoUI",
    ],
)

# The runner MUST pin a real device/OS: the default runner picks an invalid
# device and the test process exits 15.
ios_test_runner(
    name = "PeerInfoUITestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "PeerInfoUITests",
    minimum_os_version = "15.0",
    runner = ":PeerInfoUITestRunner",
    deps = [
        ":PeerInfoUITestsLib",
    ],
)
