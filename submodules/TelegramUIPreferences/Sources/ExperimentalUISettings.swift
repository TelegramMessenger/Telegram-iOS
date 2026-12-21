import Foundation
import TelegramCore
import SwiftSignalKit

public struct ExperimentalUISettings: Codable, Equatable {
    public enum VideoMessageCameraMode: String, CaseIterable {
        case legacy
        case vga
        case hdBilinear
        case hdLanczos
    }

    public struct AccountReactionOverrides: Equatable, Codable {
        public struct Item: Equatable, Codable {
            public var key: MessageReaction.Reaction
            public var messageId: EngineMessage.Id
            public var mediaId: EngineMedia.Id
            
            public init(key: MessageReaction.Reaction, messageId: EngineMessage.Id, mediaId: EngineMedia.Id) {
                self.key = key
                self.messageId = messageId
                self.mediaId = mediaId
            }
        }
        
        public var accountId: Int64
        public var items: [Item]
        
        public init(accountId: Int64, items: [Item]) {
            self.accountId = accountId
            self.items = items
        }
    }
    
    public var keepChatNavigationStack: Bool
    public var skipReadHistory: Bool
    public var alwaysDisplayTyping: Bool
    public var crashOnLongQueries: Bool
    public var chatListPhotos: Bool
    public var knockoutWallpaper: Bool
    public var foldersTabAtBottom: Bool
    public var disableVideoAspectScaling: Bool
    public var enableVoipTcp: Bool
    public var experimentalCompatibility: Bool
    public var enableDebugDataDisplay: Bool
    public var fakeGlass: Bool
    public var compressedEmojiCache: Bool
    public var localTranscription: Bool
    public var enableReactionOverrides: Bool
    public var browserExperiment: Bool
    public var accountReactionEffectOverrides: [AccountReactionOverrides]
    public var accountStickerEffectOverrides: [AccountReactionOverrides]
    public var disableQuickReaction: Bool
    public var disableLanguageRecognition: Bool
    public var disableImageContentAnalysis: Bool
    public var disableBackgroundAnimation: Bool
    public var logLanguageRecognition: Bool
    public var storiesExperiment: Bool
    public var storiesJpegExperiment: Bool
    public var crashOnMemoryPressure: Bool
    public var dustEffect: Bool
    public var disableCallV2: Bool
    public var experimentalCallMute: Bool
    // Group calls: use GroupInstanceCustomImpl instead of the default, the PeerConnection-based
    // GroupInstanceReferenceImpl (the ios_calls_group_custom_impl app-config killswitch can turn it on too;
    // live streams always use the custom engine).
    public var groupCallCustomEngine: Bool
    // 1:1 calls: an overlay on the call screen that switches the camera's codec and bitrate cap live and shows the
    // engine's latest video stats (call versions 10.0.0 and 11.0.0).
    public var callVideoDebugControls: Bool
    /// A group call's in-app screen share goes out as the camera video of the main connection, on the reference engine.
    public var groupCallScreenShareAsCamera: Bool
    /// A group call's in-app screen share may send its top simulcast layer in AV1, beside a 240p layer in H264, when the
    /// SFU lists AV1 (both engines; GroupInstanceDescriptor::allowAv1ScreencastSending, TelegramCallsUI
    /// `GroupCallEngineSelection`).
    public var groupCallAv1ScreenSharing: Bool
    /// Debug Settings ▸ "Group calls: smooth screen share (300 ms)": a screen share this user watches waits at least
    /// 300 ms between arriving and being shown (WebRTC's minimum playout delay), for smoother motion at the cost of
    /// latency; cameras keep WebRTC's own delay (TelegramCallsUI `GroupCallScreenSharePlayout`).
    public var groupCallSmoothScreenShare: Bool
    /// Debug Settings ▸ "Group calls: steady video timing": with the smooth screen share, incoming video is scheduled by
    /// tgcalls' steady model (every video of the call, cameras included; the reference engine only); without it the
    /// engine logs WebRTC's timing measured (TelegramCallsUI `GroupCallScreenSharePlayout`).
    public var groupCallSteadyVideoTiming: Bool
    /// Debug Settings ▸ "Group calls: DRED loss": the Opus DRED loss figure group calls send with, replacing the
    /// server's `group_call_dred_loss` (0: no DRED); nil: the server's (TelegramCallsUI `GroupCallDredSettings`).
    public var groupCallDredLossOverride: Int32?
    /// Debug Settings ▸ "Calls: DRED": Opus DRED in 1:1 calls on (true) or off (false) whatever the server's
    /// `audio_dred` says; nil: the server's (TelegramCallsUI `CallDredSettings`).
    public var callDredOverride: Bool?
    /// Debug Settings ▸ "Calls: video sharpening": 0 off, 1 fixed, 2 adaptive, in place of the server's
    /// `ios_call_video_sharpening`; nil: the server's (TelegramCallsUI `callVideoFilterSettings`).
    public var callVideoSharpeningOverride: Int32?
    /// Debug Settings ▸ "Calls: sharpening strength": a multiplier on adaptive sharpening's amount (default 1).
    public var callVideoSharpeningStrength: Float
    /// Debug Settings ▸ "Calls: video upscaler": Apple's low-latency upscaler on or off for the main call video, in place
    /// of the server's `ios_call_video_super_resolution`; nil: the server's.
    public var callVideoSuperResolutionOverride: Bool?
    public var allowWebViewInspection: Bool
    public var disableReloginTokens: Bool
    public var dynamicStreaming: Bool
    public var enableLocalTranslation: Bool
    public var autoBenchmarkReflectors: Bool?
    public var playerV2: Bool
    public var devRequests: Bool
    public var fakeAds: Bool
    public var conferenceDebug: Bool
    public var checkSerializedData: Bool
    public var allForumsHaveTabs: Bool
    public var debugRatingLayout: Bool
    public var enableUpdates: Bool
    public var enablePWA: Bool
    public var forceClearGlass: Bool
    public var debugRipple: Bool
    public var useInputDecEngine: Bool
    /// Debug Settings ▸ "Widgets in the runtime extension": message widgets booted from now on run in the Enhanced
    /// Security extension (iOS 26 and later, a build that embeds it), not in the app.
    public var widgetsInExtension: Bool
    /// Debug Settings ▸ "Widget engine": 0 the server's key (`ios_widgets_engine`), 1 QuickJS, 2 JavaScriptCore where it
    /// is available (MessageWidgetEngine.Override's raw values).
    public var widgetEngine: Int32
    public var coreListChatBackend: Bool
    public var coreListScrollTrace: Bool
    public var chatMediaEditorLegacy: Bool
    public var mediaGridLegacy: Bool
    public var sharedMediaGridLegacy: Bool
    public var storyLegacyVideoWriter: Bool
    public var chatLegacyVideoWriter: Bool
    public var chatSideListLegacy: Bool
    public var inputDecTextBackend: Bool
    public var respectSystemMicrophone: Bool
    public var springSendAnimation: Bool
    /// Debug Settings ▸ "Video Messages v2 (Dual)": the video message button records a dual round video (iOS 17, unless
    /// the server's `ios_killswitch_disable_dual_video_messages` is set).
    public var dualVideoMessages: Bool
    public var chatCompanion: Bool
    /// Debug Settings ▸ "Wallet: fake transfers", offered to dev accounts only (and only honoured for them): a send
    /// from the transfer form sends nothing and closes as a registered transfer would, against a fixed balance.
    public var fakeWalletTransfers: Bool
    /// Debug Settings ▸ "Profile: legacy screen": this device opens profiles on today's screen (`PeerInfoScreenImpl`)
    /// instead of Profile v2 (`ProfileScreen`), the default since 2026-12-09, except a bot whose profile is its widget
    /// page, which lives in v2 (`ProfileV2Killswitch.opensProfileV2`). Read at every open; the server killswitch
    /// `ios_killswitch_disable_profile_v2` brings today's screen back for everybody. Stored under its own key: the old
    /// opt-in flag (`profileV2`, false on nearly every install) is no longer read.
    public var profileLegacy: Bool
    /// Debug Settings ▸ "Media panel pinch zoom: off": the kill switch of the chat media panel's pinch zoom (emoji, stickers, GIFs).
    public var mediaPanelPinchZoomDisabled: Bool
    /// Debug Settings ▸ "Chat list: legacy screen [Restart App]": this device keeps the old chat list
    /// (`ChatListControllerImpl`) instead of `ChatListV2Screen`, the default since 2026-11-25. Read once per process at
    /// launch (`SharedAccountContextImpl.latchChatListV2`); the server killswitch `ios_killswitch_disable_chat_list_v2`
    /// keeps the old screen for everybody (`ChatListV2Switch`). Stored under its own key: the old opt-in flag
    /// (`chatListV2`, false on nearly every install) is no longer read.
    public var chatListLegacy: Bool
    /// Debug Settings ▸ "Settings v2 [Restart App]": the Settings tab opens on `SettingsScreen`, off by default. Read once
    /// per process at launch (`SharedAccountContextImpl.latchSettingsV2`); the server killswitch
    /// `ios_killswitch_disable_settings_v2` overrides it (`SettingsV2Switch`).
    public var settingsV2: Bool
    /// The group call screen's Captions toggle, remembered across calls (`GroupCallCaptionsController`).
    public var groupCallCaptionsEnabled: Bool
    /// The captions language; nil until one is chosen or defaulted.
    public var groupCallCaptionsLocale: String?
    public var showCrashReportAlerts: Bool?
    public var useModernVideoMessagePipeline: Bool?
    public var videoMessageCameraMode: VideoMessageCameraMode
    /// Debug Settings ▸ "Concurrent Audio Session [Restart App]": `ConcurrentManagedAudioSession`, on by default; off
    /// selects the stack (`ManagedAudioSessionImpl`) at the next launch. The server's killswitch overrides it
    /// (`ConcurrentAudioSessionSwitch`). Mirrored to `UserDefaults` (`concurrentAudioSessionDefaultsKey`, on when absent)
    /// because the audio session is created before these settings load.
    public var concurrentAudioSession: Bool
    
    public static let concurrentAudioSessionDefaultsKey = "telegram.experimental.concurrentAudioSession"

    public static var defaultSettings: ExperimentalUISettings {
        return ExperimentalUISettings(
            keepChatNavigationStack: false,
            skipReadHistory: false,
            alwaysDisplayTyping: false,
            crashOnLongQueries: false,
            chatListPhotos: false,
            knockoutWallpaper: false,
            foldersTabAtBottom: false,
            disableVideoAspectScaling: false,
            enableVoipTcp: false,
            experimentalCompatibility: false,
            enableDebugDataDisplay: false,
            fakeGlass: false,
            compressedEmojiCache: false,
            localTranscription: false,
            enableReactionOverrides: false,
            browserExperiment: false,
            accountReactionEffectOverrides: [],
            accountStickerEffectOverrides: [],
            disableQuickReaction: false,
            disableLanguageRecognition: false,
            disableImageContentAnalysis: false,
            disableBackgroundAnimation: false,
            logLanguageRecognition: false,
            storiesExperiment: false,
            storiesJpegExperiment: false,
            crashOnMemoryPressure: false,
            dustEffect: false,
            disableCallV2: false,
            experimentalCallMute: false,
            groupCallCustomEngine: false,
            callVideoDebugControls: false,
            groupCallScreenShareAsCamera: false,
            groupCallAv1ScreenSharing: false,
            groupCallSmoothScreenShare: false,
            groupCallSteadyVideoTiming: false,
            groupCallDredLossOverride: nil,
            callDredOverride: nil,
            callVideoSharpeningOverride: nil,
            callVideoSharpeningStrength: 1.0,
            callVideoSuperResolutionOverride: nil,
            allowWebViewInspection: false,
            disableReloginTokens: false,
            dynamicStreaming: false,
            enableLocalTranslation: false,
            autoBenchmarkReflectors: nil,
            playerV2: false,
            devRequests: false,
            fakeAds: false,
            conferenceDebug: false,
            checkSerializedData: false,
            allForumsHaveTabs: false,
            debugRatingLayout: false,
            enableUpdates: false,
            enablePWA: false,
            forceClearGlass: false,
            debugRipple: false,
            useInputDecEngine: false,
            widgetsInExtension: false,
            widgetEngine: 0,
            coreListChatBackend: false,
            coreListScrollTrace: false,
            chatMediaEditorLegacy: false,
            mediaGridLegacy: false,
            sharedMediaGridLegacy: false,
            storyLegacyVideoWriter: false,
            chatLegacyVideoWriter: false,
            chatSideListLegacy: false,
            inputDecTextBackend: false,
            respectSystemMicrophone: false,
            springSendAnimation: false,
            dualVideoMessages: true,
            chatCompanion: false,
            fakeWalletTransfers: false,
            profileLegacy: false,
            mediaPanelPinchZoomDisabled: false,
            chatListLegacy: false,
            settingsV2: false,
            useModernVideoMessagePipeline: nil,
            showCrashReportAlerts: nil,
            concurrentAudioSession: true
        )
    }
    
    public init(
        keepChatNavigationStack: Bool,
        skipReadHistory: Bool,
        alwaysDisplayTyping: Bool,
        crashOnLongQueries: Bool,
        chatListPhotos: Bool,
        knockoutWallpaper: Bool,
        foldersTabAtBottom: Bool,
        disableVideoAspectScaling: Bool,
        enableVoipTcp: Bool,
        experimentalCompatibility: Bool,
        enableDebugDataDisplay: Bool,
        fakeGlass: Bool,
        compressedEmojiCache: Bool,
        localTranscription: Bool,
        enableReactionOverrides: Bool,
        browserExperiment: Bool,
        accountReactionEffectOverrides: [AccountReactionOverrides],
        accountStickerEffectOverrides: [AccountReactionOverrides],
        disableQuickReaction: Bool,
        disableLanguageRecognition: Bool,
        disableImageContentAnalysis: Bool,
        disableBackgroundAnimation: Bool,
        logLanguageRecognition: Bool,
        storiesExperiment: Bool,
        storiesJpegExperiment: Bool,
        crashOnMemoryPressure: Bool,
        dustEffect: Bool,
        disableCallV2: Bool,
        experimentalCallMute: Bool,
        groupCallCustomEngine: Bool,
        callVideoDebugControls: Bool,
        groupCallScreenShareAsCamera: Bool,
        groupCallAv1ScreenSharing: Bool,
        groupCallSmoothScreenShare: Bool,
        groupCallSteadyVideoTiming: Bool,
        groupCallDredLossOverride: Int32?,
        callDredOverride: Bool?,
        callVideoSharpeningOverride: Int32?,
        callVideoSharpeningStrength: Float,
        callVideoSuperResolutionOverride: Bool?,
        allowWebViewInspection: Bool,
        disableReloginTokens: Bool,
        dynamicStreaming: Bool,
        enableLocalTranslation: Bool,
        autoBenchmarkReflectors: Bool?,
        playerV2: Bool,
        devRequests: Bool,
        fakeAds: Bool,
        conferenceDebug: Bool,
        checkSerializedData: Bool,
        allForumsHaveTabs: Bool,
        debugRatingLayout: Bool,
        enableUpdates: Bool,
        enablePWA: Bool,
        forceClearGlass: Bool,
        debugRipple: Bool,
        useInputDecEngine: Bool,
        widgetsInExtension: Bool,
        widgetEngine: Int32,
        coreListChatBackend: Bool,
        coreListScrollTrace: Bool,
        chatMediaEditorLegacy: Bool,
        mediaGridLegacy: Bool,
        sharedMediaGridLegacy: Bool,
        storyLegacyVideoWriter: Bool,
        chatLegacyVideoWriter: Bool,
        chatSideListLegacy: Bool,
        inputDecTextBackend: Bool,
        respectSystemMicrophone: Bool,
        springSendAnimation: Bool,
        dualVideoMessages: Bool = true,
        chatCompanion: Bool,
        fakeWalletTransfers: Bool,
        profileLegacy: Bool,
        mediaPanelPinchZoomDisabled: Bool = false,
        chatListLegacy: Bool,
        settingsV2: Bool = false,
        useModernVideoMessagePipeline: Bool? = nil,
        videoMessageCameraMode: VideoMessageCameraMode = .hdBilinear,
        showCrashReportAlerts: Bool? = nil,
        groupCallCaptionsEnabled: Bool = false,
        groupCallCaptionsLocale: String? = nil,
        concurrentAudioSession: Bool = true
    ) {
        self.keepChatNavigationStack = keepChatNavigationStack
        self.skipReadHistory = skipReadHistory
        self.alwaysDisplayTyping = alwaysDisplayTyping
        self.crashOnLongQueries = crashOnLongQueries
        self.chatListPhotos = chatListPhotos
        self.knockoutWallpaper = knockoutWallpaper
        self.foldersTabAtBottom = foldersTabAtBottom
        self.disableVideoAspectScaling = disableVideoAspectScaling
        self.enableVoipTcp = enableVoipTcp
        self.experimentalCompatibility = experimentalCompatibility
        self.enableDebugDataDisplay = enableDebugDataDisplay
        self.fakeGlass = fakeGlass
        self.compressedEmojiCache = compressedEmojiCache
        self.localTranscription = localTranscription
        self.enableReactionOverrides = enableReactionOverrides
        self.browserExperiment = browserExperiment
        self.accountReactionEffectOverrides = accountReactionEffectOverrides
        self.accountStickerEffectOverrides = accountStickerEffectOverrides
        self.disableQuickReaction = disableQuickReaction
        self.disableLanguageRecognition = disableLanguageRecognition
        self.disableImageContentAnalysis = disableImageContentAnalysis
        self.disableBackgroundAnimation = disableBackgroundAnimation
        self.logLanguageRecognition = logLanguageRecognition
        self.storiesExperiment = storiesExperiment
        self.storiesJpegExperiment = storiesJpegExperiment
        self.crashOnMemoryPressure = crashOnMemoryPressure
        self.dustEffect = dustEffect
        self.disableCallV2 = disableCallV2
        self.experimentalCallMute = experimentalCallMute
        self.groupCallCustomEngine = groupCallCustomEngine
        self.callVideoDebugControls = callVideoDebugControls
        self.groupCallScreenShareAsCamera = groupCallScreenShareAsCamera
        self.groupCallAv1ScreenSharing = groupCallAv1ScreenSharing
        self.groupCallSmoothScreenShare = groupCallSmoothScreenShare
        self.groupCallSteadyVideoTiming = groupCallSteadyVideoTiming
        self.groupCallDredLossOverride = groupCallDredLossOverride
        self.callDredOverride = callDredOverride
        self.callVideoSharpeningOverride = callVideoSharpeningOverride
        self.callVideoSharpeningStrength = callVideoSharpeningStrength
        self.callVideoSuperResolutionOverride = callVideoSuperResolutionOverride
        self.allowWebViewInspection = allowWebViewInspection
        self.disableReloginTokens = disableReloginTokens
        self.dynamicStreaming = dynamicStreaming
        self.enableLocalTranslation = enableLocalTranslation
        self.autoBenchmarkReflectors = autoBenchmarkReflectors
        self.playerV2 = playerV2
        self.devRequests = devRequests
        self.fakeAds = fakeAds
        self.conferenceDebug = conferenceDebug
        self.checkSerializedData = checkSerializedData
        self.allForumsHaveTabs = allForumsHaveTabs
        self.debugRatingLayout = debugRatingLayout
        self.enableUpdates = enableUpdates
        self.enablePWA = enablePWA
        self.forceClearGlass = forceClearGlass
        self.debugRipple = debugRipple
        self.useInputDecEngine = useInputDecEngine
        self.widgetsInExtension = widgetsInExtension
        self.widgetEngine = widgetEngine
        self.coreListChatBackend = coreListChatBackend
        self.coreListScrollTrace = coreListScrollTrace
        self.chatMediaEditorLegacy = chatMediaEditorLegacy
        self.mediaGridLegacy = mediaGridLegacy
        self.sharedMediaGridLegacy = sharedMediaGridLegacy
        self.storyLegacyVideoWriter = storyLegacyVideoWriter
        self.chatLegacyVideoWriter = chatLegacyVideoWriter
        self.chatSideListLegacy = chatSideListLegacy
        self.inputDecTextBackend = inputDecTextBackend
        self.respectSystemMicrophone = respectSystemMicrophone
        self.springSendAnimation = springSendAnimation
        self.dualVideoMessages = dualVideoMessages
        self.chatCompanion = chatCompanion
        self.fakeWalletTransfers = fakeWalletTransfers
        self.profileLegacy = profileLegacy
        self.mediaPanelPinchZoomDisabled = mediaPanelPinchZoomDisabled
        self.chatListLegacy = chatListLegacy
        self.settingsV2 = settingsV2
        self.showCrashReportAlerts = showCrashReportAlerts
        self.useModernVideoMessagePipeline = useModernVideoMessagePipeline
        self.videoMessageCameraMode = videoMessageCameraMode
        self.groupCallCaptionsEnabled = groupCallCaptionsEnabled
        self.groupCallCaptionsLocale = groupCallCaptionsLocale
        self.concurrentAudioSession = concurrentAudioSession
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.keepChatNavigationStack = (try container.decodeIfPresent(Int32.self, forKey: "keepChatNavigationStack") ?? 0) != 0
        self.skipReadHistory = (try container.decodeIfPresent(Int32.self, forKey: "skipReadHistory") ?? 0) != 0
        self.alwaysDisplayTyping = (try container.decodeIfPresent(Int32.self, forKey: "alwaysDisplayTyping") ?? 0) != 0
        self.crashOnLongQueries = (try container.decodeIfPresent(Int32.self, forKey: "crashOnLongQueries") ?? 0) != 0
        self.chatListPhotos = (try container.decodeIfPresent(Int32.self, forKey: "chatListPhotos") ?? 0) != 0
        self.knockoutWallpaper = (try container.decodeIfPresent(Int32.self, forKey: "knockoutWallpaper") ?? 0) != 0
        self.foldersTabAtBottom = (try container.decodeIfPresent(Int32.self, forKey: "foldersTabAtBottom") ?? 0) != 0
        self.disableVideoAspectScaling = (try container.decodeIfPresent(Int32.self, forKey: "disableVideoAspectScaling") ?? 0) != 0
        self.enableVoipTcp = (try container.decodeIfPresent(Int32.self, forKey: "enableVoipTcp") ?? 0) != 0
        self.experimentalCompatibility = (try container.decodeIfPresent(Int32.self, forKey: "experimentalCompatibility") ?? 0) != 0
        self.enableDebugDataDisplay = (try container.decodeIfPresent(Int32.self, forKey: "enableDebugDataDisplay") ?? 0) != 0
        self.fakeGlass = (try container.decodeIfPresent(Int32.self, forKey: "fakeGlass") ?? 0) != 0
        self.compressedEmojiCache = (try container.decodeIfPresent(Int32.self, forKey: "compressedEmojiCache") ?? 0) != 0
        self.localTranscription = (try container.decodeIfPresent(Int32.self, forKey: "localTranscription") ?? 0) != 0
        self.enableReactionOverrides = try container.decodeIfPresent(Bool.self, forKey: "enableReactionOverrides") ?? false
        self.browserExperiment = try container.decodeIfPresent(Bool.self, forKey: "browserExperiment") ?? false
        self.accountReactionEffectOverrides = (try? container.decodeIfPresent([AccountReactionOverrides].self, forKey: "accountReactionEffectOverrides")) ?? []
        self.accountStickerEffectOverrides = (try? container.decodeIfPresent([AccountReactionOverrides].self, forKey: "accountStickerEffectOverrides")) ?? []
        self.disableQuickReaction = try container.decodeIfPresent(Bool.self, forKey: "disableQuickReaction") ?? false
        self.disableLanguageRecognition = try container.decodeIfPresent(Bool.self, forKey: "disableLanguageRecognition") ?? false
        self.disableImageContentAnalysis = try container.decodeIfPresent(Bool.self, forKey: "disableImageContentAnalysis") ?? false
        self.disableBackgroundAnimation = try container.decodeIfPresent(Bool.self, forKey: "disableBackgroundAnimation") ?? false
        self.logLanguageRecognition = try container.decodeIfPresent(Bool.self, forKey: "logLanguageRecognition") ?? false
        self.storiesExperiment = try container.decodeIfPresent(Bool.self, forKey: "storiesExperiment") ?? false
        self.storiesJpegExperiment = try container.decodeIfPresent(Bool.self, forKey: "storiesJpegExperiment") ?? false
        self.crashOnMemoryPressure = try container.decodeIfPresent(Bool.self, forKey: "crashOnMemoryPressure") ?? false
        self.dustEffect = try container.decodeIfPresent(Bool.self, forKey: "dustEffect") ?? false
        self.disableCallV2 = try container.decodeIfPresent(Bool.self, forKey: "disableCallV2") ?? false
        self.experimentalCallMute = try container.decodeIfPresent(Bool.self, forKey: "experimentalCallMute") ?? false
        self.groupCallCustomEngine = try container.decodeIfPresent(Bool.self, forKey: "groupCallCustomEngine") ?? false
        self.callVideoDebugControls = try container.decodeIfPresent(Bool.self, forKey: "callVideoDebugControls") ?? false
        self.groupCallScreenShareAsCamera = try container.decodeIfPresent(Bool.self, forKey: "groupCallScreenShareAsCamera") ?? false
        self.groupCallAv1ScreenSharing = try container.decodeIfPresent(Bool.self, forKey: "groupCallAv1ScreenSharing") ?? false
        self.groupCallSmoothScreenShare = try container.decodeIfPresent(Bool.self, forKey: "groupCallSmoothScreenShare") ?? false
        self.groupCallSteadyVideoTiming = try container.decodeIfPresent(Bool.self, forKey: "groupCallSteadyVideoTiming") ?? false
        self.groupCallDredLossOverride = try container.decodeIfPresent(Int32.self, forKey: "groupCallDredLossOverride")
        self.callDredOverride = try container.decodeIfPresent(Bool.self, forKey: "callDredOverride")
        self.callVideoSharpeningOverride = try container.decodeIfPresent(Int32.self, forKey: "callVideoSharpeningOverride")
        // A Double: Postbox's adapted coder has no Float and traps on one.
        self.callVideoSharpeningStrength = (try container.decodeIfPresent(Double.self, forKey: "callVideoSharpeningStrength")).map { Float($0) } ?? 1.0
        self.callVideoSuperResolutionOverride = try container.decodeIfPresent(Bool.self, forKey: "callVideoSuperResolutionOverride")
        self.allowWebViewInspection = try container.decodeIfPresent(Bool.self, forKey: "allowWebViewInspection") ?? false
        self.disableReloginTokens = try container.decodeIfPresent(Bool.self, forKey: "disableReloginTokens") ?? false
        self.dynamicStreaming = try container.decodeIfPresent(Bool.self, forKey: "dynamicStreaming_v2") ?? false
        self.enableLocalTranslation = try container.decodeIfPresent(Bool.self, forKey: "enableLocalTranslation") ?? false
        // "forceSpeechAnalyzer" (Debug Settings ▸ "Force SpeechAnalyzer", removed 2026-11-25) may still be stored: not read.
        self.autoBenchmarkReflectors = try container.decodeIfPresent(Bool.self, forKey: "autoBenchmarkReflectors")
        self.playerV2 = try container.decodeIfPresent(Bool.self, forKey: "playerV2") ?? false
        self.devRequests = try container.decodeIfPresent(Bool.self, forKey: "devRequests") ?? false
        self.fakeAds = try container.decodeIfPresent(Bool.self, forKey: "fakeAds") ?? false
        self.conferenceDebug = try container.decodeIfPresent(Bool.self, forKey: "conferenceDebug") ?? false
        self.checkSerializedData = try container.decodeIfPresent(Bool.self, forKey: "checkSerializedData") ?? false
        self.allForumsHaveTabs = try container.decodeIfPresent(Bool.self, forKey: "allForumsHaveTabs") ?? false
        self.debugRatingLayout = try container.decodeIfPresent(Bool.self, forKey: "debugRatingLayout") ?? false
        self.enableUpdates = try container.decodeIfPresent(Bool.self, forKey: "enableUpdates") ?? false
        self.enablePWA = try container.decodeIfPresent(Bool.self, forKey: "enablePWA") ?? false
        self.forceClearGlass = try container.decodeIfPresent(Bool.self, forKey: "forceClearGlass") ?? false
        self.debugRipple = try container.decodeIfPresent(Bool.self, forKey: "debugRipple") ?? false
        // `?? false` like its neighbours: an existing settings blob predates this key, and a
        // decode failure here would reset every other experimental flag the user has set.
        self.useInputDecEngine = try container.decodeIfPresent(Bool.self, forKey: "useInputDecEngine") ?? false
        self.widgetsInExtension = try container.decodeIfPresent(Bool.self, forKey: "widgetsInExtension") ?? false
        self.widgetEngine = try container.decodeIfPresent(Int32.self, forKey: "widgetEngine") ?? 0
        self.coreListChatBackend = try container.decodeIfPresent(Bool.self, forKey: "coreListChatBackend") ?? false
        self.coreListScrollTrace = try container.decodeIfPresent(Bool.self, forKey: "coreListScrollTrace") ?? false
        self.chatMediaEditorLegacy = try container.decodeIfPresent(Bool.self, forKey: "chatMediaEditorLegacy") ?? false
        self.mediaGridLegacy = try container.decodeIfPresent(Bool.self, forKey: "mediaGridLegacy") ?? false
        self.sharedMediaGridLegacy = try container.decodeIfPresent(Bool.self, forKey: "sharedMediaGridLegacy") ?? false
        self.storyLegacyVideoWriter = try container.decodeIfPresent(Bool.self, forKey: "storyLegacyVideoWriter") ?? false
        self.chatLegacyVideoWriter = try container.decodeIfPresent(Bool.self, forKey: "chatLegacyVideoWriter") ?? false
        self.chatSideListLegacy = try container.decodeIfPresent(Bool.self, forKey: "chatSideListLegacy") ?? false
        self.inputDecTextBackend = try container.decodeIfPresent(Bool.self, forKey: "inputDecTextBackend") ?? false
        self.respectSystemMicrophone = try container.decodeIfPresent(Bool.self, forKey: "respectSystemMicrophone") ?? false
        self.springSendAnimation = try container.decodeIfPresent(Bool.self, forKey: "springSendAnimation") ?? false
        self.dualVideoMessages = try container.decodeIfPresent(Bool.self, forKey: "dualVideoMessages") ?? true
        self.chatCompanion = try container.decodeIfPresent(Bool.self, forKey: "chatCompanion") ?? false
        self.fakeWalletTransfers = try container.decodeIfPresent(Bool.self, forKey: "fakeWalletTransfers") ?? false
        self.profileLegacy = try container.decodeIfPresent(Bool.self, forKey: "profileLegacy") ?? false
        self.mediaPanelPinchZoomDisabled = try container.decodeIfPresent(Bool.self, forKey: "mediaPanelPinchZoomDisabled") ?? false
        self.chatListLegacy = try container.decodeIfPresent(Bool.self, forKey: "chatListLegacy") ?? false
        self.settingsV2 = try container.decodeIfPresent(Bool.self, forKey: "settingsV2") ?? false
        self.showCrashReportAlerts = try container.decodeIfPresent(Bool.self, forKey: "showCrashReportAlerts")
        self.useModernVideoMessagePipeline = try container.decodeIfPresent(Bool.self, forKey: "useModernVideoMessagePipeline")
        self.videoMessageCameraMode = (try container.decodeIfPresent(String.self, forKey: "videoMessageCameraMode")).flatMap(VideoMessageCameraMode.init(rawValue:)) ?? .hdBilinear
        self.groupCallCaptionsEnabled = try container.decodeIfPresent(Bool.self, forKey: "groupCallCaptionsEnabled") ?? false
        self.groupCallCaptionsLocale = try container.decodeIfPresent(String.self, forKey: "groupCallCaptionsLocale")
        self.concurrentAudioSession = try container.decodeIfPresent(Bool.self, forKey: "concurrentAudioSession") ?? true
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode((self.keepChatNavigationStack ? 1 : 0) as Int32, forKey: "keepChatNavigationStack")
        try container.encode((self.skipReadHistory ? 1 : 0) as Int32, forKey: "skipReadHistory")
        try container.encode((self.alwaysDisplayTyping ? 1 : 0) as Int32, forKey: "alwaysDisplayTyping")
        try container.encode((self.crashOnLongQueries ? 1 : 0) as Int32, forKey: "crashOnLongQueries")
        try container.encode((self.chatListPhotos ? 1 : 0) as Int32, forKey: "chatListPhotos")
        try container.encode((self.knockoutWallpaper ? 1 : 0) as Int32, forKey: "knockoutWallpaper")
        try container.encode((self.foldersTabAtBottom ? 1 : 0) as Int32, forKey: "foldersTabAtBottom")
        try container.encode((self.disableVideoAspectScaling ? 1 : 0) as Int32, forKey: "disableVideoAspectScaling")
        try container.encode((self.enableVoipTcp ? 1 : 0) as Int32, forKey: "enableVoipTcp")
        try container.encode((self.experimentalCompatibility ? 1 : 0) as Int32, forKey: "experimentalCompatibility")
        try container.encode((self.enableDebugDataDisplay ? 1 : 0) as Int32, forKey: "enableDebugDataDisplay")
        try container.encode((self.fakeGlass ? 1 : 0) as Int32, forKey: "fakeGlass")
        try container.encode((self.compressedEmojiCache ? 1 : 0) as Int32, forKey: "compressedEmojiCache")
        try container.encode((self.localTranscription ? 1 : 0) as Int32, forKey: "localTranscription")
        try container.encode(self.enableReactionOverrides, forKey: "enableReactionOverrides")
        try container.encode(self.browserExperiment, forKey: "browserExperiment")
        try container.encode(self.accountReactionEffectOverrides, forKey: "accountReactionEffectOverrides")
        try container.encode(self.accountStickerEffectOverrides, forKey: "accountStickerEffectOverrides")
        try container.encode(self.disableQuickReaction, forKey: "disableQuickReaction")
        try container.encode(self.disableLanguageRecognition, forKey: "disableLanguageRecognition")
        try container.encode(self.disableImageContentAnalysis, forKey: "disableImageContentAnalysis")
        try container.encode(self.disableBackgroundAnimation, forKey: "disableBackgroundAnimation")
        try container.encode(self.logLanguageRecognition, forKey: "logLanguageRecognition")
        try container.encode(self.storiesExperiment, forKey: "storiesExperiment")
        try container.encode(self.storiesJpegExperiment, forKey: "storiesJpegExperiment")
        try container.encode(self.crashOnMemoryPressure, forKey: "crashOnMemoryPressure")
        try container.encode(self.dustEffect, forKey: "dustEffect")
        try container.encode(self.disableCallV2, forKey: "disableCallV2")
        try container.encode(self.experimentalCallMute, forKey: "experimentalCallMute")
        try container.encode(self.groupCallCustomEngine, forKey: "groupCallCustomEngine")
        try container.encode(self.callVideoDebugControls, forKey: "callVideoDebugControls")
        try container.encode(self.groupCallScreenShareAsCamera, forKey: "groupCallScreenShareAsCamera")
        try container.encode(self.groupCallAv1ScreenSharing, forKey: "groupCallAv1ScreenSharing")
        try container.encode(self.groupCallSmoothScreenShare, forKey: "groupCallSmoothScreenShare")
        try container.encode(self.groupCallSteadyVideoTiming, forKey: "groupCallSteadyVideoTiming")
        try container.encodeIfPresent(self.groupCallDredLossOverride, forKey: "groupCallDredLossOverride")
        try container.encodeIfPresent(self.callDredOverride, forKey: "callDredOverride")
        try container.encodeIfPresent(self.callVideoSharpeningOverride, forKey: "callVideoSharpeningOverride")
        try container.encode(Double(self.callVideoSharpeningStrength), forKey: "callVideoSharpeningStrength")
        try container.encodeIfPresent(self.callVideoSuperResolutionOverride, forKey: "callVideoSuperResolutionOverride")
        try container.encode(self.allowWebViewInspection, forKey: "allowWebViewInspection")
        try container.encode(self.disableReloginTokens, forKey: "disableReloginTokens")
        try container.encode(self.dynamicStreaming, forKey: "dynamicStreaming")
        try container.encode(self.enableLocalTranslation, forKey: "enableLocalTranslation")
        try container.encodeIfPresent(self.autoBenchmarkReflectors, forKey: "autoBenchmarkReflectors")
        try container.encodeIfPresent(self.playerV2, forKey: "playerV2")
        try container.encodeIfPresent(self.devRequests, forKey: "devRequests")
        try container.encodeIfPresent(self.fakeAds, forKey: "fakeAds")
        try container.encodeIfPresent(self.conferenceDebug, forKey: "conferenceDebug")
        try container.encodeIfPresent(self.checkSerializedData, forKey: "checkSerializedData")
        try container.encodeIfPresent(self.allForumsHaveTabs, forKey: "allForumsHaveTabs")
        try container.encodeIfPresent(self.debugRatingLayout, forKey: "debugRatingLayout")
        try container.encodeIfPresent(self.enableUpdates, forKey: "enableUpdates")
        try container.encodeIfPresent(self.enablePWA, forKey: "enablePWA")
        try container.encodeIfPresent(self.forceClearGlass, forKey: "forceClearGlass")
        try container.encodeIfPresent(self.debugRipple, forKey: "debugRipple")
        try container.encodeIfPresent(self.useInputDecEngine, forKey: "useInputDecEngine")
        try container.encodeIfPresent(self.widgetsInExtension, forKey: "widgetsInExtension")
        try container.encodeIfPresent(self.widgetEngine, forKey: "widgetEngine")
        try container.encodeIfPresent(self.coreListChatBackend, forKey: "coreListChatBackend")
        try container.encodeIfPresent(self.coreListScrollTrace, forKey: "coreListScrollTrace")
        try container.encodeIfPresent(self.chatMediaEditorLegacy, forKey: "chatMediaEditorLegacy")
        try container.encodeIfPresent(self.mediaGridLegacy, forKey: "mediaGridLegacy")
        try container.encodeIfPresent(self.sharedMediaGridLegacy, forKey: "sharedMediaGridLegacy")
        try container.encodeIfPresent(self.storyLegacyVideoWriter, forKey: "storyLegacyVideoWriter")
        try container.encodeIfPresent(self.chatLegacyVideoWriter, forKey: "chatLegacyVideoWriter")
        try container.encodeIfPresent(self.chatSideListLegacy, forKey: "chatSideListLegacy")
        try container.encodeIfPresent(self.inputDecTextBackend, forKey: "inputDecTextBackend")
        try container.encodeIfPresent(self.respectSystemMicrophone, forKey: "respectSystemMicrophone")
        try container.encodeIfPresent(self.springSendAnimation, forKey: "springSendAnimation")
        try container.encodeIfPresent(self.dualVideoMessages, forKey: "dualVideoMessages")
        try container.encodeIfPresent(self.chatCompanion, forKey: "chatCompanion")
        try container.encodeIfPresent(self.fakeWalletTransfers, forKey: "fakeWalletTransfers")
        try container.encode(self.profileLegacy, forKey: "profileLegacy")
        try container.encode(self.mediaPanelPinchZoomDisabled, forKey: "mediaPanelPinchZoomDisabled")
        try container.encode(self.chatListLegacy, forKey: "chatListLegacy")
        try container.encode(self.settingsV2, forKey: "settingsV2")
        try container.encodeIfPresent(self.showCrashReportAlerts, forKey: "showCrashReportAlerts")
        try container.encodeIfPresent(self.useModernVideoMessagePipeline, forKey: "useModernVideoMessagePipeline")
        try container.encode(self.videoMessageCameraMode.rawValue, forKey: "videoMessageCameraMode")
        try container.encode(self.groupCallCaptionsEnabled, forKey: "groupCallCaptionsEnabled")
        try container.encodeIfPresent(self.groupCallCaptionsLocale, forKey: "groupCallCaptionsLocale")
        try container.encode(self.concurrentAudioSession, forKey: "concurrentAudioSession")
    }
}

public func updateExperimentalUISettingsInteractively(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (ExperimentalUISettings) -> ExperimentalUISettings) -> Signal<Void, NoError> {
    return accountManager.transaction { transaction -> Void in
        transaction.updateSharedData(ApplicationSpecificSharedDataKeys.experimentalUISettings, { entry in
            let currentSettings: ExperimentalUISettings
            if let entry = entry?.get(ExperimentalUISettings.self) {
                currentSettings = entry
            } else {
                currentSettings = .defaultSettings
            }
            return SharedPreferencesEntry(f(currentSettings))
        })
    }
}
