load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@build_bazel_rules_apple//apple:ios.bzl", "ios_unit_test")
load("@build_bazel_rules_apple//apple/testing/default_runner:ios_test_runner.bzl", "ios_test_runner")

swift_library(
    name = "GalleryUI",
    module_name = "GalleryUI",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/UrlWhitelist",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TextFormat:TextFormat",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramUniversalVideoContent:TelegramUniversalVideoContent",
        "//submodules/WebsiteType:WebsiteType",
        "//submodules/ScreenCaptureDetection:ScreenCaptureDetection",
        "//submodules/OpenInExternalAppUI:OpenInExternalAppUI",
        "//submodules/SwipeToDismissGesture:SwipeToDismissGesture",
        "//submodules/CheckNode:CheckNode",
        "//submodules/AppBundle:AppBundle",
        "//submodules/StickerPackPreviewUI:StickerPackPreviewUI",
        "//submodules/OverlayStatusController:OverlayStatusController",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/UrlEscaping:UrlEscaping",
        "//submodules/ManagedAnimationNode:ManagedAnimationNode",
        "//submodules/ContextUI:ContextUI",
        "//submodules/SaveToCameraRoll:SaveToCameraRoll",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/ImageContentAnalysis:ImageContentAnalysis",
        "//submodules/TextSelectionNode:TextSelectionNode",
        "//submodules/Speak:Speak",
        "//submodules/UndoUI:UndoUI",
        "//submodules/InvisibleInkDustNode:InvisibleInkDustNode",
        "//submodules/TranslateUI:TranslateUI",
        "//submodules/ShimmerEffect:ShimmerEffect",
        "//submodules/Utils/RangeSet:RangeSet",
        "//submodules/TelegramUI/Components/TextNodeWithEntities:TextNodeWithEntities",
        "//submodules/TelegramUI/Components/AnimationCache:AnimationCache",
        "//submodules/TelegramUI/Components/MultiAnimationRenderer:MultiAnimationRenderer",
        "//submodules/TelegramUI/Components/SliderContextItem",
        "//submodules/TelegramUI/Components/SectionTitleContextItem",
        "//submodules/TooltipUI",
        "//submodules/TelegramNotices",
        "//submodules/Pasteboard",
        "//submodules/TelegramUI/Components/Chat/ChatRichTextEditorComposer",
        "//submodules/TelegramUI/Components/Chat/ChatMessageItemCommon",
        "//submodules/AdUI",
        "//submodules/TelegramUI/Components/Ads/AdsInfoScreen",
        "//submodules/TelegramUI/Components/Ads/AdsReportScreen",
        "//submodules/UrlHandling",
        "//submodules/TelegramUI/Components/SaveProgressScreen",
        "//submodules/TelegramUI/Components/RasterizedCompositionComponent",
        "//submodules/TelegramUI/Components/BadgeComponent",
        "//submodules/TelegramUI/Components/AnimatedTextComponent",
        "//submodules/TelegramUI/Components/LottieComponent",
        "//submodules/Components/MultilineTextComponent",
        "//submodules/Components/MultilineTextWithEntitiesComponent",
        "//submodules/Components/BundleIconComponent",
        "//submodules/Components/BalancedTextComponent",
        "//submodules/Components/ComponentDisplayAdapters",
        "//submodules/ComponentFlow",
        "//submodules/TelegramUI/Components/ToastComponent",
        "//submodules/SemanticStatusNode",
        "//submodules/TelegramUI/Components/PlainButtonComponent",
        "//submodules/AvatarNode",
        "//submodules/PhotoResources",
        "//submodules/TelegramUI/Components/EdgeEffect",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent",
        "//submodules/TelegramUI/Components/GlassControls",
        "//submodules/TelegramUI/Components/VideoPlaybackControlsComponent",
        "//submodules/TelegramUI/Components/VideoCaptions",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictation",
        "//submodules/TelegramUI/Components/Settings/SpeechToTextSettingsScreen",
        "//submodules/UIKitRuntimeUtils",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "GalleryUITestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]),
    deps = [
        ":GalleryUI",
    ],
)

# The runner MUST pin a real device/OS: the default runner picks an invalid
# device and the test process exits 15.
ios_test_runner(
    name = "GalleryUITestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)

ios_unit_test(
    name = "GalleryUITests",
    minimum_os_version = "15.0",
    runner = ":GalleryUITestRunner",
    deps = [
        ":GalleryUITestsLib",
    ],
    visibility = [
        "//visibility:public",
    ],
)
