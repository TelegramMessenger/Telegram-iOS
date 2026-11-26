load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "WebUI",
    module_name = "WebUI",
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
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/AccountContext:AccountContext",
        "//submodules/AttachmentUI:AttachmentUI",
        "//submodules/HexColor:HexColor",
        "//submodules/PhotoResources:PhotoResources",
        "//submodules/MediaResources",
        "//submodules/ShimmerEffect:ShimmerEffect",
        "//submodules/LegacyComponents:LegacyComponents",
        "//submodules/UrlHandling:UrlHandling",
        "//submodules/MoreButtonNode:MoreButtonNode",
        "//submodules/TelegramUI/Components/MoreHeaderButton",
        "//submodules/BotPaymentsUI:BotPaymentsUI",
        "//submodules/PromptUI:PromptUI",
        "//submodules/PhoneNumberFormat:PhoneNumberFormat",
        "//submodules/QrCodeUI:QrCodeUI",
        "//submodules/InstantPageUI:InstantPageUI",
        "//submodules/CheckNode:CheckNode",
        "//submodules/Markdown:Markdown",
        "//submodules/TextFormat:TextFormat",
        "//submodules/LocalAuth",
        "//submodules/InstantPageCache",
        "//submodules/OpenInExternalAppUI",
        "//submodules/ComponentFlow",
        "//submodules/TelegramUI/Components/EmojiStatusComponent",
        "//submodules/UndoUI",
        "//submodules/OverlayStatusController",
        "//submodules/TelegramUIPreferences",
        "//submodules/Components/LottieAnimationComponent",
        "//submodules/TelegramUI/Components/EmojiTextAttachmentView",
        "//submodules/TelegramUI/Components/Gifts/GiftAnimationComponent",
        "//submodules/TelegramUI/Components/ListItemComponentAdaptor",
        "//submodules/TelegramUI/Components/ListSectionComponent",
        "//submodules/TelegramUI/Components/ListActionItemComponent",
        "//submodules/TelegramUI/Components/Chat/ChatMessageItemImpl",
        "//submodules/TelegramUI/Components/PremiumPeerShortcutComponent",
        "//submodules/DeviceLocationManager",
        "//submodules/DeviceAccess",
        "//submodules/TelegramUI/Components/Utils/GenerateStickerPlaceholderImage",
        "//submodules/AvatarNode",
        "//submodules/TelegramUI/Components/GlassBarButtonComponent",
        "//submodules/Components/BundleIconComponent",
        "//submodules/TelegramUI/Components/LottieComponent",
        "//submodules/TelegramUI/Components/AlertComponent",
        "//submodules/TelegramUI/Components/AvatarComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertCheckComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertTransferHeaderComponent",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "WebUITestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":WebUI",
        "//submodules/Display:Display",
    ],
)

ios_test_runner(
    name = "WebUITestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "WebUITests",
    minimum_os_version = "15.0",
    runner = ":WebUITestRunner",
    deps = [
        ":WebUITestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
