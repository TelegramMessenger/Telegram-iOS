import Foundation
import UIKit
import UserNotifications
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import WebProxyTransport
import Display
import ComponentFlow
import TelegramPresentationData
import TelegramCallsUI
import TelegramAudio
import TelegramUIPreferences
import TelegramStringFormatting
import AccountContext
import TextSelectionNode
import DeviceLocationManager
import ItemListUI
import LegacyUI
import ChatListUI
import ChatListV2Model
import SettingsModel
import ChatListV2Screen
import PeerInfoUI
import SettingsUI
import SimBindingScreen
import PasscodeUI
import UrlHandling
import LegacyMediaPickerUI
import LegacyComponents
import LocalMediaResources
import OverlayStatusController
import AlertUI
import PresentationDataUtils
import OpenUserGeneratedUrl
import LocationUI
import AppLock
import WallpaperBackgroundNode
import InAppPurchaseManager
import PremiumUI
import StickerPackPreviewUI
import ChatControllerInteraction
import ChatPresentationInterfaceState
import StorageUsageScreen
import DebugSettingsUI
import MediaPickerUI
import ChatMediaEditorScreen
import Photos
import TextFormat
import ChatTextLinkEditUI
import AttachmentTextInputPanelNode
import ChatEntityKeyboardInputNode
import HashtagSearchUI
import PeerInfoStoryGridScreen
import TelegramAccountAuxiliaryMethods
import PeerSelectionController
import LegacyMessageInputPanel
import StatisticsUI
import ChatHistoryEntry
import ChatMessageItem
import ChatMessageItemImpl
import DatabaseKey
import ChatRecentActionsController
import PeerInfoScreen
import PeerInfoPaneNode
import MessageWidget
import ChatQrCodeScreen
import QrStudioScreen
import UndoUI
import ChatMessageNotificationItem
import ChatbotSetupScreen
import BusinessLocationSetupScreen
import BusinessHoursSetupScreen
import AutomaticBusinessMessageSetupScreen
import CollectibleItemInfoScreen
import StickerPickerScreen
import MediaEditor
import MediaEditorScreen
import SaveToCameraRoll
import AVFoundation
import BusinessIntroSetupScreen
import TelegramNotices
import BotSettingsScreen
import Camera
import CameraScreen
import BirthdayPickerScreen
import StarsTransactionsScreen
import StarsPurchaseScreen
import StarsTransferScreen
import StarsTransactionScreen
import StarsWithdrawalScreen
import MiniAppListScreen
import GiftOptionsScreen
import GiftViewScreen
import StarsIntroScreen
import WalletScreen
import WalletReceiveScreen
import WalletImportScreen
import WalletSettingsScreen
import WalletAppsScreen
import WalletWordsScreen
import WalletInfoScreen
import WalletConnectScreen
import WalletContext
import WalletTransactionScreen
import WalletUsernameCollectibleComponent
import WalletCollectibleScreen
import WalletPeerSelectionScreen
import ContentReportScreen
import AffiliateProgramSetupScreen
import GalleryUI
import ShareController
import ShareScreen
import AccountFreezeInfoScreen
import JoinSubjectScreen
import OldChannelsController
import InviteLinksUI
import GiftStoreScreen
import SendInviteLinkScreen
import CommunitiesScreen
import CommunityAddScreen
import CommunityEditScreen
import CommunityRequestsScreen
import CommunityViewScreen
import PostSuggestionsSettingsScreen
import ForumSettingsScreen
import ForumCreateTopicScreen
import GlassBackgroundComponent
import AttachmentFileController
import NewContactScreen
import PasskeysScreen
import GiftDemoScreen
import ChatTextLinkEditUI
import CocoonInfoScreen
import GiftCraftScreen
import ChatParticipantRightsScreen
import PeerCopyProtectionInfoScreen
import ChatRankInfoScreen
import PollStatsScreen
import RankChatPreviewItem
import TextProcessingScreen
import CreateBotScreen
import EmojiStatusSelectionComponent
import EntityKeyboard
import PeerInfoCommon
import ProfileScreen

private final class AccountUserInterfaceInUseContext {
    let subscribers = Bag<(Bool) -> Void>()
    let tokens = Bag<Void>()

    var isEmpty: Bool {
        return self.tokens.isEmpty && self.subscribers.isEmpty
    }
}

/// `premium` is the stored account peer's Premium status with the user limits for it: the context starts with them, so a
/// decision made as the account opens (the tab bar's News tab, for `news_feed = premium`) sees the account as it is.
typealias AccountInitialData = (limitsConfiguration: LimitsConfiguration?, contentSettings: ContentSettings?, appConfiguration: AppConfiguration?, availableReplyColors: EngineAvailableColorOptions, availableProfileColors: EngineAvailableColorOptions, premium: (isPremium: Bool, userLimits: EngineConfiguration.UserLimits)?)

private struct AccountAttributes: Equatable {
    let sortIndex: Int32
    let isTestingEnvironment: Bool
    let backupData: AccountBackupData?
    let isSupportUser: Bool
}

private enum AddedAccountResult {
    case upgrading(Float)
    case ready(AccountRecordId, Account?, Int32, AccountInitialData)
}

/// Which accounts a batch of opened accounts holds: all that were added, or, on a cold start with several accounts,
/// the primary one first and then the rest.
private enum AddedAccountsStage {
    case all
    case primary
    case rest
}

private enum AddedAccountsResult {
    case upgrading(Float)
    case ready([(AccountRecordId, Account?, Int32, AccountInitialData)])
}

private var testHasInstance = false

public final class SharedAccountContextImpl: SharedAccountContext {
    public let mainWindow: Window1?
    public let applicationBindings: TelegramApplicationBindings
    public let sharedContainerPath: String
    public let basePath: String
    public let networkArguments: NetworkInitializationArguments
    public let accountManager: AccountManager<TelegramAccountManagerTypes>
    public let appLockContext: AppLockContext
    public var notificationController: NotificationContainerController? {
        didSet {
            if self.notificationController !== oldValue {
                if let oldValue {
                    oldValue.setBlocking(nil)
                }
            }
        }
    }
    
    private let navigateToChatImpl: (AccountRecordId, EnginePeer.Id, EngineMessage.Id?, Bool) -> Void
    
    private let apsNotificationToken: Signal<Data?, NoError>
    private let voipNotificationToken: Signal<Data?, NoError>
    
    public let firebaseSecretStream: Signal<[String: String], NoError>
    
    private let authorizationPushConfigurationValue = Promise<AuthorizationCodePushNotificationConfiguration?>(nil)
    public var authorizationPushConfiguration: Signal<AuthorizationCodePushNotificationConfiguration?, NoError> {
        return self.authorizationPushConfigurationValue.get()
    }
    
    private var activeAccountsValue: (primary: AccountContext?, accounts: [(AccountRecordId, AccountContext, Int32)], currentAuth: UnauthorizedAccount?)?
    private let activeAccountsPromise = Promise<(primary: AccountContext?, accounts: [(AccountRecordId, AccountContext, Int32)], currentAuth: UnauthorizedAccount?)>()
    public var activeAccountContexts: Signal<(primary: AccountContext?, accounts: [(AccountRecordId, AccountContext, Int32)], currentAuth: UnauthorizedAccount?), NoError> {
        return self.activeAccountsPromise.get()
    }
    private var didPublishActiveAccounts = false
    private let launchPrimaryAccountContextPromise = Promise<AccountContext?>()
    /// The primary account's context on a cold start with several accounts, as soon as it is ready and before
    /// `activeAccountContexts` publishes it with all the others: the app's root, the Settings tab's avatar and the wakeup
    /// manager (which keeps the primary's connection from here, `AppDelegate`) use it.
    /// `activeAccountContexts` still publishes every account at once, which its users that look an account up by id
    /// (incoming calls, notifications) rely on.
    public var launchPrimaryAccountContext: Signal<AccountContext?, NoError> {
        return self.launchPrimaryAccountContextPromise.get()
    }
    private let managedAccountDisposables = DisposableDict<AccountRecordId>()
    private let activeAccountsWithInfoPromise = Promise<(primary: AccountRecordId?, accounts: [AccountWithInfo])>()
    public var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> {
        return self.activeAccountsWithInfoPromise.get()
    }
    
    private var activeUnauthorizedAccountValue: UnauthorizedAccount?
    /// The feed item's theme for the app's theme (`makeChatMessageFeedItemTheme`), kept so the item's theme stays the same
    /// object from one row update to the next: the chat's resources are cached per theme object.
    private var chatMessageFeedItemTheme: (base: PresentationTheme, theme: PresentationTheme)?
    private let activeUnauthorizedAccountPromise = Promise<UnauthorizedAccount?>()
    public var activeUnauthorizedAccount: Signal<UnauthorizedAccount?, NoError> {
        return self.activeUnauthorizedAccountPromise.get()
    }
    
    private let registeredNotificationTokensDisposable = MetaDisposable()
    
    public let mediaManager: MediaManager
    public let contactDataManager: DeviceContactDataManager?
    public let locationManager: DeviceLocationManager?
    public var callManager: PresentationCallManager?
    let hasInAppPurchases: Bool
    let testingEnvironment: Bool

    private var callStateDisposable: Disposable?

    /// The profile opens in flight (`pushPeerInfoController`): only the latest one pushes, app-wide.
    private var profileOpenGate = ProfileLatestOnlyGate()
    private var profileOpenTask: Task<Void, Never>?
    
    private(set) var currentCallStatusBarNode: CallStatusBarNodeImpl?
    
    private var callDisposable: Disposable?
    private var groupCallDisposable: Disposable?
    
    private var callController: CallController?
    /// The current call's Picture in Picture window (`TelegramCallsUI/CLAUDE.md`, "Picture in Picture"): it lives as
    /// long as the call, not its screen.
    private var callPictureInPictureCoordinator: CallPictureInPictureCoordinator?
    
    private var currentCall: PresentationCurrentCall?
    
    public let hasOngoingCall = ValuePromise<Bool>(false)
    private var awaitingCallConnectionDisposable: Disposable?
    private var callPeerDisposable: Disposable?
    private var callIsConferenceDisposable: Disposable?
    
    private var callUnlockVideoNotificationState: CallUnlockVideoNotificationState?
    private var callUnlockVideoNotificationInternalId: CallSessionInternalId?
    private var callUnlockVideoNotificationDisposable: Disposable?
    private var callUnlockVideoNotificationTimer: SwiftSignalKit.Timer?
    
    private var groupCallController: VoiceChatController?
    public var currentGroupCallController: ViewController? {
        return self.groupCallController
    }
    private var hasGroupCallOnScreenValue: Bool = false
    private let hasGroupCallOnScreenPromise = Promise<Bool>(false)
    public var hasGroupCallOnScreen: Signal<Bool, NoError> {
        return self.hasGroupCallOnScreenPromise.get()
    }
    
    private var streamController: MediaStreamComponentController?
    
    private var immediateHasOngoingCallValue = Atomic<Bool>(value: false)
    public var immediateHasOngoingCall: Bool {
        return self.immediateHasOngoingCallValue.with { $0 }
    }
    private var hasOngoingCallDisposable: Disposable?
    
    public let enablePreloads = Promise<Bool>()
    public let hasPreloadBlockingContent = Promise<Bool>(false)
    public let deviceContactPhoneNumbers = Promise<Set<String>>(Set())
    
    private var accountUserInterfaceInUseContexts: [AccountRecordId: AccountUserInterfaceInUseContext] = [:]
    
    var switchingData: (settingsController: (SettingsController & ViewController)?, chatListController: ChatListController?, chatListBadge: String?, chatListBadgeAccessibilityValue: String?) = (nil, nil, nil, nil)
    
    private let _currentPresentationData: Atomic<PresentationData>
    public var currentPresentationData: Atomic<PresentationData> {
        return self._currentPresentationData
    }
    private let _presentationData = Promise<PresentationData>()
    public var presentationData: Signal<PresentationData, NoError> {
        return self._presentationData.get()
    }
    private let presentationDataDisposable = MetaDisposable()
    
    public let currentInAppNotificationSettings: Atomic<InAppNotificationSettings>
    private var inAppNotificationSettingsDisposable: Disposable?
    
    public var currentAutomaticMediaDownloadSettings: MediaAutoDownloadSettings
    private let _automaticMediaDownloadSettings = Promise<MediaAutoDownloadSettings>()
    public var automaticMediaDownloadSettings: Signal<MediaAutoDownloadSettings, NoError> {
        return self._automaticMediaDownloadSettings.get()
    }
    
    public private(set) var energyUsageSettings: EnergyUsageSettings
    
    public let currentAutodownloadSettings: Atomic<AutodownloadSettings>
    private let _autodownloadSettings = Promise<AutodownloadSettings>()
    private var currentAutodownloadSettingsDisposable = MetaDisposable()
    
    public let currentMediaInputSettings: Atomic<MediaInputSettings>
    private var mediaInputSettingsDisposable: Disposable?
    
    public let currentMediaDisplaySettings: Atomic<MediaDisplaySettings>
    private var mediaDisplaySettingsDisposable: Disposable?
    
    public let currentChatSettings: Atomic<ChatSettings>
    private var chatSettingsDisposable: Disposable?
    
    public let currentStickerSettings: Atomic<StickerSettings>
    private var stickerSettingsDisposable: Disposable?
    
    private let automaticMediaDownloadSettingsDisposable = MetaDisposable()
    
    private var immediateExperimentalUISettingsValue = Atomic<ExperimentalUISettings>(value: ExperimentalUISettings.defaultSettings)
    
    /// Which chat list screen the factory makes, decided once per process (`latchChatListV2`): account switches,
    /// temporary contexts and later opens all get the same screen. Nil (the old screen) until decided.
    private let chatListV2Latch = ChatListV2Latch()
    var chatListV2Enabled: Bool? {
        return self.chatListV2Latch.decision
    }
    /// Which Settings tab the root controller builds, decided once per process (`latchSettingsV2`). Nil (today's tab)
    /// until decided.
    private let settingsV2Latch = SettingsV2Latch()
    var settingsV2Enabled: Bool? {
        return self.settingsV2Latch.decision
    }
    public var immediateExperimentalUISettings: ExperimentalUISettings {
        return self.immediateExperimentalUISettingsValue.with { $0 }
    }
    private var experimentalUISettingsDisposable: Disposable?
    
    public var presentGlobalController: (ViewController, Any?) -> Void = { _, _ in }
    public var presentCrossfadeController: () -> Void = {}
    
    private let displayUpgradeProgress: (Float?) -> Void
    
    private var spotlightDataContext: SpotlightDataContext?
    private var widgetDataContext: WidgetDataContext?
    
    private weak var appDelegate: AppDelegate?
    
    /// The database key's move (main app only), run once per launch when every account has opened, and again by an app
    /// configuration with its kill switch on (`AccountContextImpl`).
    let databaseKeyMigration: DatabaseKeyMigration?
    /// Whether this launch's move has run (trigger 1, below). Read and written on the main queue only: the accounts
    /// handler sets it, and `AccountContextImpl`'s configuration handler reads it.
    private(set) var didRunDatabaseKeyMigration = false
    
    private var invalidatedApsToken: Data?
    
    private let energyUsageAutomaticDisposable = MetaDisposable()
    private var webProxyCarrierHost: WebProxyCarrierWindowHost?
    
    init(mainWindow: Window1?, sharedContainerPath: String, basePath: String, encryptionParameters: EngineValueBoxEncryptionParameters, accountManager: AccountManager<TelegramAccountManagerTypes>, appLockContext: AppLockContext, notificationController: NotificationContainerController?, applicationBindings: TelegramApplicationBindings, initialPresentationDataAndSettings: InitialPresentationDataAndSettings, networkArguments: NetworkInitializationArguments, hasInAppPurchases: Bool, rootPath: String, legacyBasePath: String?, apsNotificationToken: Signal<Data?, NoError>, voipNotificationToken: Signal<Data?, NoError>, firebaseSecretStream: Signal<[String: String], NoError>, setNotificationCall: @escaping (PresentationCall?) -> Void, navigateToChat: @escaping (AccountRecordId, EnginePeer.Id, EngineMessage.Id?, Bool) -> Void, displayUpgradeProgress: @escaping (Float?) -> Void = { _ in }, appDelegate: AppDelegate?, testingEnvironment: Bool = false) {
        assert(Queue.mainQueue().isCurrent())

        precondition(!testHasInstance)
        testHasInstance = true
        
        self.appDelegate = appDelegate
        self.mainWindow = mainWindow
        self.applicationBindings = applicationBindings
        self.sharedContainerPath = sharedContainerPath
        self.basePath = basePath
        self.networkArguments = networkArguments
        self.accountManager = accountManager
        self.navigateToChatImpl = navigateToChat
        self.displayUpgradeProgress = displayUpgradeProgress
        self.appLockContext = appLockContext
        self.notificationController = notificationController
        self.hasInAppPurchases = hasInAppPurchases
        self.testingEnvironment = testingEnvironment

        self.accountManager.mediaBox.fetchCachedResourceRepresentation = { (resource, representation) -> Signal<EngineCachedMediaResourceRepresentationResult, NoError> in
            return fetchCachedSharedResourceRepresentation(accountManager: accountManager, resource: resource, representation: representation)
        }
        
        self.apsNotificationToken = apsNotificationToken
        self.voipNotificationToken = voipNotificationToken
        
        self.firebaseSecretStream = firebaseSecretStream
        
        self.authorizationPushConfigurationValue.set(apsNotificationToken |> map { data -> AuthorizationCodePushNotificationConfiguration? in
            guard let data else {
                return nil
            }
            let sandbox: Bool
            #if DEBUG
            sandbox = true
            #else
            sandbox = false
            #endif
            return AuthorizationCodePushNotificationConfiguration(
                token: hexString(data),
                isSandbox: sandbox
            )
        })
                
        if applicationBindings.isMainApp {
            self.locationManager = DeviceLocationManager(queue: Queue.mainQueue())
            self.contactDataManager = DeviceContactDataManagerImpl(accountManager: accountManager)
            // The main app's `appBundleId` is the base bundle id (AppDelegate), whose app group names the key's
            // keychain access group. `encryptionParameters` holds the key AppDelegate resolved this launch.
            self.databaseKeyMigration = DatabaseKeyMigration(rootPath: rootPath, baseAppBundleId: applicationBindings.appBundleId, resolvedKey: encryptionParameters.key.data + encryptionParameters.salt.data, accountManager: accountManager)
        } else {
            self.locationManager = nil
            self.contactDataManager = nil
            self.databaseKeyMigration = nil
        }
        
        self._currentPresentationData = Atomic(value: initialPresentationDataAndSettings.presentationData)
        self.currentAutomaticMediaDownloadSettings = initialPresentationDataAndSettings.automaticMediaDownloadSettings
        self.currentAutodownloadSettings = Atomic(value: initialPresentationDataAndSettings.autodownloadSettings)
        self.currentMediaInputSettings = Atomic(value: initialPresentationDataAndSettings.mediaInputSettings)
        self.currentMediaDisplaySettings = Atomic(value: initialPresentationDataAndSettings.mediaDisplaySettings)
        self.currentStickerSettings = Atomic(value: initialPresentationDataAndSettings.stickerSettings)
        self.currentInAppNotificationSettings = Atomic(value: initialPresentationDataAndSettings.inAppNotificationSettings)
        self.currentChatSettings = Atomic(value: initialPresentationDataAndSettings.chatSettings)
        
        if automaticEnergyUsageShouldBeOnNow(settings: self.currentAutomaticMediaDownloadSettings) {
            self.energyUsageSettings = EnergyUsageSettings.powerSavingDefault
        } else {
            self.energyUsageSettings = self.currentAutomaticMediaDownloadSettings.energyUsageSettings
        }
        
        let presentationData: Signal<PresentationData, NoError> = .single(initialPresentationDataAndSettings.presentationData)
        |> then(
            updatedPresentationData(accountManager: self.accountManager, applicationInForeground: self.applicationBindings.applicationInForeground, systemUserInterfaceStyle: mainWindow?.systemUserInterfaceStyle ?? .single(.light))
        )
        self._presentationData.set(presentationData)
        self._automaticMediaDownloadSettings.set(.single(initialPresentationDataAndSettings.automaticMediaDownloadSettings)
        |> then(accountManager.sharedData(keys: [SharedDataKeys.autodownloadSettings, ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings])
            |> map { sharedData in
                let autodownloadSettings: AutodownloadSettings = sharedData.entries[SharedDataKeys.autodownloadSettings]?.get(AutodownloadSettings.self) ?? .defaultSettings
                let automaticDownloadSettings: MediaAutoDownloadSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.automaticMediaDownloadSettings]?.get(MediaAutoDownloadSettings.self) ?? .defaultSettings
                return automaticDownloadSettings.updatedWithAutodownloadSettings(autodownloadSettings)
            }
        ))
        
        self.mediaManager = MediaManagerImpl(accountManager: accountManager, inForeground: applicationBindings.applicationInForeground, presentationData: presentationData)
        
        self.mediaManager.overlayMediaManager.updatePossibleEmbeddingItem = { [weak self] item in
            guard let strongSelf = self else {
                return
            }
            guard let navigationController = strongSelf.mainWindow?.viewController as? NavigationController else {
                return
            }
            var content: NavigationControllerDropContent?
            if let item = item {
                content = NavigationControllerDropContent(
                    position: item.position,
                    item: VideoNavigationControllerDropContentItem(
                        itemNode: item.itemNode
                    )
                )
            }
            
            navigationController.updatePossibleControllerDropContent(content: content)
        }
        
        self.mediaManager.overlayMediaManager.embedPossibleEmbeddingItem = { [weak self] item in
            guard let strongSelf = self else {
                return false
            }
            guard let navigationController = strongSelf.mainWindow?.viewController as? NavigationController else {
                return false
            }
            let content = NavigationControllerDropContent(
                position: item.position,
                item: VideoNavigationControllerDropContentItem(
                    itemNode: item.itemNode
                )
            )
            
            return navigationController.acceptPossibleControllerDropContent(content: content)
        }
        
        self._autodownloadSettings.set(.single(initialPresentationDataAndSettings.autodownloadSettings)
        |> then(accountManager.sharedData(keys: [SharedDataKeys.autodownloadSettings])
            |> map { sharedData in
                let autodownloadSettings: AutodownloadSettings = sharedData.entries[SharedDataKeys.autodownloadSettings]?.get(AutodownloadSettings.self) ?? .defaultSettings
                return autodownloadSettings
            }
        ))
        
        self.presentationDataDisposable.set((self.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] next in
            if let strongSelf = self {
                var stringsUpdated = false
                var themeUpdated = false
                var themeNameUpdated = false
                let _ = strongSelf.currentPresentationData.modify { current in
                    if next.strings !== current.strings {
                        stringsUpdated = true
                    }
                    if next.theme !== current.theme {
                        themeUpdated = true
                    }
                    if next.theme.name != current.theme.name {
                        themeNameUpdated = true
                    }
                    return next
                }
                ComponentAccessibilityStrings.on = next.strings.VoiceOver_Common_On
                ComponentAccessibilityStrings.off = next.strings.VoiceOver_Common_Off
                ComponentAccessibilityStrings.close = next.strings.Common_Close
                ComponentAccessibilityStrings.done = next.strings.Common_Done
                ComponentAccessibilityStrings.back = next.strings.Common_Back
                ComponentAccessibilityStrings.search = next.strings.Common_Search
                ComponentAccessibilityStrings.more = next.strings.Common_More
                OverlayStatusControllerAccessibilityStrings.loading = next.strings.Channel_NotificationLoading
                OverlayStatusControllerAccessibilityStrings.done = next.strings.Common_Done
                if stringsUpdated {
                    updateLegacyLocalization(strings: next.strings)
                }
                if themeUpdated {
                    updateLegacyTheme()
                    
                    /*if #available(iOS 13.0, *) {
                        let userInterfaceStyle: UIUserInterfaceStyle
                        if strongSelf.currentPresentationData.with({ $0 }).theme.overallDarkAppearance {
                            userInterfaceStyle = .dark
                        } else {
                            userInterfaceStyle = .light
                        }
                        if let eventView = strongSelf.mainWindow?.hostView.eventView, eventView.overrideUserInterfaceStyle != userInterfaceStyle {
                            eventView.overrideUserInterfaceStyle = userInterfaceStyle
                        }
                    }*/
                }
                if themeNameUpdated {
                    strongSelf.presentCrossfadeController()
                }
            }
        }))
        
        self.inAppNotificationSettingsDisposable = (self.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.inAppNotificationSettings])
        |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            if let strongSelf = self {
                if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.inAppNotificationSettings]?.get(InAppNotificationSettings.self) {
                    let _ = strongSelf.currentInAppNotificationSettings.swap(settings)
                }
            }
        })
        
        self.mediaInputSettingsDisposable = (self.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.mediaInputSettings])
        |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            if let strongSelf = self {
                if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.mediaInputSettings]?.get(MediaInputSettings.self) {
                    let _ = strongSelf.currentMediaInputSettings.swap(settings)
                }
            }
        })
        
        self.mediaDisplaySettingsDisposable = (self.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.mediaDisplaySettings])
        |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            if let strongSelf = self {
                if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.mediaDisplaySettings]?.get(MediaDisplaySettings.self) {
                    let _ = strongSelf.currentMediaDisplaySettings.swap(settings)
                }
            }
        })
        
        self.stickerSettingsDisposable = (self.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.stickerSettings])
        |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            if let strongSelf = self {
                if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.stickerSettings]?.get(StickerSettings.self) {
                    let _ = strongSelf.currentStickerSettings.swap(settings)
                }
            }
        })
        
        self.chatSettingsDisposable = (self.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.chatSettings])
        |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            if let strongSelf = self {
                if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.chatSettings]?.get(ChatSettings.self) {
                    let _ = strongSelf.currentChatSettings.swap(settings)
                }
            }
        })
        
        let immediateExperimentalUISettingsValue = self.immediateExperimentalUISettingsValue
        let _ = immediateExperimentalUISettingsValue.swap(initialPresentationDataAndSettings.experimentalUISettings)
        
        GlassBackgroundView.useCustomGlassImpl = immediateExperimentalUISettingsValue.with({ $0.fakeGlass })
        ManagedAudioSessionImpl.respectsSystemRecordingInput = immediateExperimentalUISettingsValue.with({ $0.respectSystemMicrophone })
        MediaEditorVideoExport.forceLegacyStoryWriter = immediateExperimentalUISettingsValue.with({ $0.storyLegacyVideoWriter })
        MediaEditorVideoExport.forceLegacyChatWriter = immediateExperimentalUISettingsValue.with({ $0.chatLegacyVideoWriter })
        
        self.experimentalUISettingsDisposable = (self.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.experimentalUISettings])
        |> deliverOnMainQueue).start(next: { sharedData in
            if let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) {
                let _ = immediateExperimentalUISettingsValue.swap(settings)
                
                flatBuffers_checkedGet = settings.checkSerializedData
                GlassBackgroundView.useCustomGlassImpl = settings.fakeGlass
                ManagedAudioSessionImpl.respectsSystemRecordingInput = settings.respectSystemMicrophone
                MediaEditorVideoExport.forceLegacyStoryWriter = settings.storyLegacyVideoWriter
                MediaEditorVideoExport.forceLegacyChatWriter = settings.chatLegacyVideoWriter
                // Read at the next launch, before these settings load (see MediaManager.swift).
                if UserDefaults.standard.bool(forKey: ExperimentalUISettings.concurrentAudioSessionDefaultsKey) != settings.concurrentAudioSession {
                    UserDefaults.standard.set(settings.concurrentAudioSession, forKey: ExperimentalUISettings.concurrentAudioSessionDefaultsKey)
                }
            }
        })
        
        let _ = self.contactDataManager?.personNameDisplayOrder().start(next: { order in
            let _ = updateContactSettingsInteractively(accountManager: accountManager, { settings in
                var settings = settings
                settings.nameDisplayOrder = order
                return settings
            }).start()
        })
        
        self.automaticMediaDownloadSettingsDisposable.set(self._automaticMediaDownloadSettings.get().start(next: { [weak self] next in
            if let strongSelf = self {
                strongSelf.currentAutomaticMediaDownloadSettings = next
                
                if automaticEnergyUsageShouldBeOnNow(settings: next) {
                    strongSelf.energyUsageSettings = EnergyUsageSettings.powerSavingDefault
                } else {
                    strongSelf.energyUsageSettings = next.energyUsageSettings
                }
                strongSelf.energyUsageAutomaticDisposable.set((automaticEnergyUsageShouldBeOn(settings: next)
                |> deliverOnMainQueue).start(next: { value in
                    if let strongSelf = self {
                        if value {
                            strongSelf.energyUsageSettings = EnergyUsageSettings.powerSavingDefault
                        } else {
                            strongSelf.energyUsageSettings = next.energyUsageSettings
                        }
                    }
                }))
            }
        }))
        
        self.currentAutodownloadSettingsDisposable.set(self._autodownloadSettings.get().start(next: { [weak self] next in
            if let strongSelf = self {
                let _ = strongSelf.currentAutodownloadSettings.swap(next)
            }
        }))
        
        let startTime = CFAbsoluteTimeGetCurrent()
        
        let differenceDisposable = MetaDisposable()
        let _ = (accountManager.accountRecords()
        |> map { view -> (AccountRecordId?, [AccountRecordId: AccountAttributes], (AccountRecordId, Bool)?) in
            print("SharedAccountContextImpl: records appeared in \(CFAbsoluteTimeGetCurrent() - startTime)")
            
            var result: [AccountRecordId: AccountAttributes] = [:]
            for record in view.records {
                let isLoggedOut = record.attributes.contains(where: { attribute in
                    if case .loggedOut = attribute {
                        return true
                    } else {
                        return false
                    }
                })
                if isLoggedOut {
                    continue
                }
                let isTestingEnvironment = record.attributes.contains(where: { attribute in
                    if case let .environment(environment) = attribute, case .test = environment.environment {
                        return true
                    } else {
                        return false
                    }
                })
                var backupData: AccountBackupData?
                var sortIndex: Int32 = 0
                var isSupportUser = false
                for attribute in record.attributes {
                    if case let .sortOrder(sortOrder) = attribute {
                        sortIndex = sortOrder.order
                    } else if case let .backupData(backupDataValue) = attribute {
                        backupData = backupDataValue.data
                    } else if case .supportUserInfo = attribute, !"".isEmpty {
                        isSupportUser = true
                    }
                }
                result[record.id] = AccountAttributes(sortIndex: sortIndex, isTestingEnvironment: isTestingEnvironment, backupData: backupData, isSupportUser: isSupportUser)
            }
            let authRecord: (AccountRecordId, Bool)? = view.currentAuthAccount.flatMap({ authAccount in
                let isTestingEnvironment = authAccount.attributes.contains(where: { attribute in
                    if case let .environment(environment) = attribute, case .test = environment.environment {
                        return true
                    } else {
                        return false
                    }
                })
                return (authAccount.id, isTestingEnvironment)
            })
            return (view.currentRecord?.id, result, authRecord)
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            if lhs.0 != rhs.0 {
                return false
            }
            if lhs.1 != rhs.1 {
                return false
            }
            if lhs.2?.0 != rhs.2?.0 {
                return false
            }
            if lhs.2?.1 != rhs.2?.1 {
                return false
            }
            return true
        })
        |> deliverOnMainQueue).start(next: { primaryId, records, authRecord in
            var addedSignals: [(AccountRecordId, Signal<AddedAccountResult, NoError>)] = []
            var addedAuthSignal: Signal<UnauthorizedAccount?, NoError> = .single(nil)
            for (id, attributes) in records {
                if self.activeAccountsValue?.accounts.firstIndex(where: { $0.0 == id}) == nil {
                    addedSignals.append((id, accountWithId(accountManager: accountManager, networkArguments: networkArguments, id: id, encryptionParameters: encryptionParameters, supplementary: !applicationBindings.isMainApp, isSupportUser: attributes.isSupportUser, rootPath: rootPath, beginWithTestingEnvironment: attributes.isTestingEnvironment, backupData: attributes.backupData, auxiliaryMethods: makeTelegramAccountAuxiliaryMethods(uploadInBackground: appDelegate?.uploadInBackround), encryptsDatabase: applicationBindings.isMainApp)
                    |> mapToSignal { result -> Signal<AddedAccountResult, NoError> in
                        switch result {
                            case let .authorized(account):
                                setupAccount(account, fetchCachedResourceRepresentation: fetchCachedResourceRepresentation, transformOutgoingMessageMedia: transformOutgoingMessageMedia)
                                let engine = TelegramEngine(account: account)
                                return combineLatest(
                                    engine.data.get(
                                        TelegramEngine.EngineData.Item.Configuration.Limits(),
                                        TelegramEngine.EngineData.Item.Configuration.ContentSettings(),
                                        TelegramEngine.EngineData.Item.Configuration.App(),
                                        TelegramEngine.EngineData.Item.Configuration.AvailableColorOptions(scope: .replies),
                                        TelegramEngine.EngineData.Item.Configuration.AvailableColorOptions(scope: .profile)
                                    ),
                                    engine.data.get(
                                        TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId),
                                        TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false),
                                        TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true)
                                    )
                                )
                                |> map { configuration, premiumData -> AddedAccountResult in
                                    let (limitsConfiguration, contentSettings, appConfiguration, availableReplyColors, availableProfileColors) = configuration
                                    let (accountPeer, userLimits, premiumUserLimits) = premiumData
                                    let isPremium = accountPeer?.isPremium ?? false
                                    return .ready(id, account, attributes.sortIndex, (limitsConfiguration._asLimits(), contentSettings, appConfiguration, availableReplyColors, availableProfileColors, (isPremium, isPremium ? premiumUserLimits : userLimits)))
                                }
                            case let .upgrading(progress):
                                return .single(.upgrading(progress))
                            default:
                                return .single(.ready(id, nil, attributes.sortIndex, (nil, nil, nil, EngineAvailableColorOptions(hash: 0, options: []), EngineAvailableColorOptions(hash: 0, options: []), nil)))
                        }
                    }))
                }
            }
            if let authRecord = authRecord, authRecord.0 != self.activeAccountsValue?.currentAuth?.id {
                addedAuthSignal = accountWithId(accountManager: accountManager, networkArguments: networkArguments, id: authRecord.0, encryptionParameters: encryptionParameters, supplementary: !applicationBindings.isMainApp, isSupportUser: false, rootPath: rootPath, beginWithTestingEnvironment: authRecord.1, backupData: nil, auxiliaryMethods: makeTelegramAccountAuxiliaryMethods(uploadInBackground: appDelegate?.uploadInBackround), encryptsDatabase: applicationBindings.isMainApp)
                |> mapToSignal { result -> Signal<UnauthorizedAccount?, NoError> in
                    switch result {
                        case let .unauthorized(account):
                            return .single(account)
                        case .upgrading:
                            return .complete()
                        default:
                            return .single(nil)
                    }
                }
            }
            
            let mapAddedResults: ([AddedAccountResult]) -> AddedAccountsResult = { results in
                var readyAccounts: [(AccountRecordId, Account?, Int32, AccountInitialData)] = []
                var totalProgress: Float = 0.0
                var hasItemsWithProgress = false
                for result in results {
                    switch result {
                        case let .ready(id, account, sortIndex, initialData):
                            readyAccounts.append((id, account, sortIndex, initialData))
                            totalProgress += 1.0
                        case let .upgrading(progress):
                            hasItemsWithProgress = true
                            totalProgress += progress
                    }
                }
                if hasItemsWithProgress, !results.isEmpty {
                    return .upgrading(totalProgress / Float(results.count))
                } else {
                    return .ready(readyAccounts)
                }
            }

            let mappedAddedAccounts: Signal<(AddedAccountsResult, AddedAccountsStage), NoError>
            if self.activeAccountsValue == nil, let primaryId, addedSignals.count > 1, let primarySignal = addedSignals.first(where: { $0.0 == primaryId })?.1 {
                // Cold start with several accounts: the primary account is processed as soon as it is ready and handed
                // to the app's root (`launchPrimaryAccountContext`), so the chat list does not wait for the slowest of
                // the others (each opens its database and network). The others are processed together once all of them
                // are ready, through the same code below, and only then is `activeAccountContexts` published, with all
                // of them. A database upgrade of the primary account shows its progress; one of the others, which
                // finishes after the app is on screen, does not. A primary account that opens unauthorized falls back
                // to one batch.
                let otherSignals = addedSignals.filter({ $0.0 != primaryId }).map(\.1)
                mappedAddedAccounts = primarySignal
                |> mapToSignal { primaryResult -> Signal<(AddedAccountsResult, AddedAccountsStage), NoError> in
                    switch primaryResult {
                    case let .upgrading(progress):
                        return .single((.upgrading(progress), .primary))
                    case let .ready(_, account, _, _):
                        if account != nil {
                            return .single((mapAddedResults([primaryResult]), .primary))
                            |> then(combineLatest(queue: .mainQueue(), otherSignals)
                            |> filter { results in
                                return !results.contains(where: { result in
                                    if case .upgrading = result {
                                        return true
                                    } else {
                                        return false
                                    }
                                })
                            }
                            |> map { results -> (AddedAccountsResult, AddedAccountsStage) in
                                return (mapAddedResults(results), .rest)
                            })
                        } else {
                            return combineLatest(queue: .mainQueue(), otherSignals)
                            |> map { results -> (AddedAccountsResult, AddedAccountsStage) in
                                return (mapAddedResults([primaryResult] + results), .all)
                            }
                        }
                    }
                }
            } else {
                mappedAddedAccounts = combineLatest(queue: .mainQueue(), addedSignals.map(\.1))
                |> map { results -> (AddedAccountsResult, AddedAccountsStage) in
                    return (mapAddedResults(results), .all)
                }
            }

            differenceDisposable.set((combineLatest(queue: .mainQueue(), mappedAddedAccounts, addedAuthSignal)
            |> deliverOnMainQueue).start(next: { mappedAddedAccountsAndStage, authAccount in
                print("SharedAccountContextImpl: accounts processed in \(CFAbsoluteTimeGetCurrent() - startTime)")
                let (mappedAddedAccounts, stage) = mappedAddedAccountsAndStage

                var addedAccounts: [(AccountRecordId, Account?, Int32, AccountInitialData)] = []
                switch mappedAddedAccounts {
                    case let .upgrading(progress):
                        self.displayUpgradeProgress(progress)
                        return
                    case let .ready(value):
                        addedAccounts = value
                }
                
                self.displayUpgradeProgress(nil)
                
                var hadUpdates = false
                if self.activeAccountsValue == nil {
                    self.activeAccountsValue = (nil, [], nil)
                    hadUpdates = true
                }
                
                struct AccountPeerKey: Hashable {
                    let peerId: EnginePeer.Id
                    let isTestingEnvironment: Bool
                }
                
                var existingAccountPeerKeys = Set<AccountPeerKey>()
                if case .rest = stage {
                    // A duplicate of the primary account's peer is removed as it would have been in one batch.
                    for (_, context, _) in self.activeAccountsValue!.accounts {
                        existingAccountPeerKeys.insert(AccountPeerKey(peerId: context.account.peerId, isTestingEnvironment: context.account.testingEnvironment))
                    }
                }
                for accountRecord in addedAccounts {
                    if let account = accountRecord.1 {
                        if existingAccountPeerKeys.contains(AccountPeerKey(peerId: account.peerId, isTestingEnvironment: account.testingEnvironment)) {
                            let _ = accountManager.transaction({ transaction in
                                transaction.updateRecord(accountRecord.0, { _ in
                                    return nil
                                })
                            }).start()
                        } else {
                            existingAccountPeerKeys.insert(AccountPeerKey(peerId: account.peerId, isTestingEnvironment: account.testingEnvironment))
                            if let index = self.activeAccountsValue?.accounts.firstIndex(where: { $0.0 == account.id }) {
                                self.activeAccountsValue?.accounts.remove(at: index)
                                self.managedAccountDisposables.set(nil, forKey: account.id)
                                assertionFailure()
                            }

                            let context = AccountContextImpl(sharedContext: self, account: account, limitsConfiguration: accountRecord.3.limitsConfiguration ?? .defaultValue, contentSettings: accountRecord.3.contentSettings ?? .default, appConfiguration: accountRecord.3.appConfiguration ?? .defaultValue, availableReplyColors: accountRecord.3.availableReplyColors, availableProfileColors: accountRecord.3.availableProfileColors, premium: accountRecord.3.premium)

                            self.activeAccountsValue!.accounts.append((account.id, context, accountRecord.2))
                            
                            self.managedAccountDisposables.set(self.updateAccountBackupData(account: account).start(), forKey: account.id)
                            account.resetStateManagement()
                            hadUpdates = true
                        }
                    } else {
                        Logger.shared.log("SharedAccountContext", "removing record \(accountRecord.0): its account opened unauthorized")
                        let _ = accountManager.transaction({ transaction in
                            transaction.updateRecord(accountRecord.0, { _ in
                                return nil
                            })
                        }).start()
                    }
                }
                var removedIds: [AccountRecordId] = []
                for id in self.activeAccountsValue!.accounts.map({ $0.0 }) {
                    if records[id] == nil {
                        removedIds.append(id)
                    }
                }
                for id in removedIds {
                    hadUpdates = true
                    if let index = self.activeAccountsValue?.accounts.firstIndex(where: { $0.0 == id }) {
                        self.activeAccountsValue?.accounts.remove(at: index)
                        self.managedAccountDisposables.set(nil, forKey: id)
                    }
                }
                var primary: AccountContext?
                if let primaryId = primaryId {
                    if let index = self.activeAccountsValue?.accounts.firstIndex(where: { $0.0 == primaryId }) {
                        primary = self.activeAccountsValue?.accounts[index].1
                    }
                }
                if primary == nil && !self.activeAccountsValue!.accounts.isEmpty {
                    primary = self.activeAccountsValue!.accounts.first?.1
                }
                if primary !== self.activeAccountsValue!.primary {
                    hadUpdates = true
                    self.activeAccountsValue!.primary?.account.postbox.clearCaches()
                    self.activeAccountsValue!.primary?.account.resetCachedData()
                    self.activeAccountsValue!.primary = primary
                }
                if self.activeAccountsValue!.currentAuth?.id != authRecord?.0 {
                    hadUpdates = true
                    self.activeAccountsValue!.currentAuth?.postbox.clearCaches()
                    self.activeAccountsValue!.currentAuth = nil
                }
                if let authAccount = authAccount {
                    hadUpdates = true
                    self.activeAccountsValue!.currentAuth = authAccount
                }
                if case .primary = stage {
                    if let primary = self.activeAccountsValue!.primary {
                        launchSyncMark(accountId: primary.account.id, .primaryReady)
                        self.launchPrimaryAccountContextPromise.set(.single(primary))
                    }
                    return
                }
                if hadUpdates || !self.didPublishActiveAccounts {
                    if !self.didPublishActiveAccounts {
                        for (id, _, _) in self.activeAccountsValue!.accounts {
                            launchSyncMark(accountId: id, .accountsPublished)
                        }
                    }
                    self.didPublishActiveAccounts = true
                    self.launchPrimaryAccountContextPromise.set(.never())
                    self.activeAccountsValue!.accounts.sort(by: { $0.2 < $1.2 })
                    self.activeAccountsPromise.set(.single(self.activeAccountsValue!))
                    
                    self.performAccountSettingsImportIfNecessary()
                }
                
                // The database key's move, once per launch, at the first publication with a context for every record,
                // with the kill switch as the accounts' stored configurations have it. A record removed above (opened
                // unauthorized, or a duplicate) leaves this pass short of one; the pass its removal causes publishes
                // nothing new, but finds every remaining record open.
                if self.didPublishActiveAccounts, !self.didRunDatabaseKeyMigration, let databaseKeyMigration = self.databaseKeyMigration {
                    let openAccounts = self.activeAccountsValue!.accounts
                    if records.keys.allSatisfy({ id in openAccounts.contains(where: { $0.0 == id }) }) {
                        self.didRunDatabaseKeyMigration = true
                        let killSwitchValues = openAccounts.map { _, context, _ -> (isTestingEnvironment: Bool, value: Any?) in
                            return (isTestingEnvironment: context.account.testingEnvironment, value: context.currentAppConfiguration.with { $0 }.data?[DatabaseKeyMigration.killSwitchKey])
                        }
                        databaseKeyMigration.run(killSwitch: databaseKeyKillSwitchIsOn(accounts: killSwitchValues, debugOverride: DatabaseKeyMigration.debugKillSwitchOverride))
                    }
                }
                
                if self.activeAccountsValue!.primary == nil && self.activeAccountsValue!.currentAuth == nil {
                    self.beginNewAuth(testingEnvironment: self.testingEnvironment)
                }
            }))
        })
        
        self.activeAccountsWithInfoPromise.set(self.activeAccountContexts
        |> mapToSignal { primary, accounts, _ -> Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> in
            return combineLatest(accounts.map { _, context, _ -> Signal<AccountWithInfo?, NoError> in
                return context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                |> map { peer -> AccountWithInfo? in
                    guard let peer = peer else {
                        return nil
                    }
                    return AccountWithInfo(account: context.account, peer: peer)
                }
                |> distinctUntilChanged
            })
            |> map { accountsWithInfo -> (primary: AccountRecordId?, accounts: [AccountWithInfo]) in
                var accountsWithInfoResult: [AccountWithInfo] = []
                for info in accountsWithInfo {
                    if let info = info {
                        accountsWithInfoResult.append(info)
                    }
                }
                return (primary?.account.id, accountsWithInfoResult)
            }
        })
        
        if let mainWindow = mainWindow, applicationBindings.isMainApp {
            let webProxyCarrierHost = WebProxyCarrierWindowHost(containerView: mainWindow.hostView.containerView)
            self.webProxyCarrierHost = webProxyCarrierHost
            WebProxyTransport.shared.setViewHost(webProxyCarrierHost)

            let callManager = PresentationCallManagerImpl(accountManager: self.accountManager, getDeviceAccessData: { [self] in
                return (self.currentPresentationData.with { $0 }, { [weak self] c, a in
                    self?.presentGlobalController(c, a)
                }, {
                    applicationBindings.openSettings()
                })
            }, isMediaPlaying: { [weak self] in
                guard let strongSelf = self else {
                    return false
                }
                var result = false
                let _ = (strongSelf.mediaManager.globalMediaPlayerState
                |> take(1)
                |> deliverOnMainQueue).start(next: { state in
                    if let (_, playbackState, _) = state, case let .state(value) = playbackState, case .playing = value.status.status {
                        result = true
                    }
                })
                return result
            }, resumeMediaPlayback: { [weak self] in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.mediaManager.playlistControl(.playback(.play), type: nil)
            }, audioSession: self.mediaManager.audioSession, activeAccounts: self.activeAccountContexts |> map { _, accounts, _ in
                return Array(accounts.map({ $0.1 }))
            })
            self.callManager = callManager
            
            self.callDisposable = (callManager.currentCallSignal
            |> deliverOnMainQueue).start(next: { [weak self] call in
                guard let self else {
                    return
                }
                
                if let call {
                    self.updateCurrentCall(call: .call(call))
                } else if let current = self.currentCall, case .call = current {
                    self.updateCurrentCall(call: nil)
                }
                
                /*if call !== self.call {
                    let previousCall = self.call
                    self.call = call
                    
                    self.callController?.dismiss()
                    self.callController = nil
                    self.hasOngoingCall.set(false)
                    self.callState.set(.single(nil))
                    
                    if let previousCall, let groupCallController = self.groupCallController {
                        var matches = false
                        switch groupCallController.call {
                        case let .conferenceSource(conferenceSource):
                            if conferenceSource === previousCall {
                                matches = true
                            }
                        case let .group(groupCall):
                            if (groupCall as? PresentationGroupCallImpl)?.upgradedConferenceCall === previousCall {
                                matches = true
                            }
                        }
                        
                        if matches {
                            self.groupCallController = nil
                            groupCallController.dismiss(closing: true, manual: false)
                        }
                    }
                    
                    self.notificationController?.setBlocking(nil)
                    
                    self.callPeerDisposable?.dispose()
                    self.callPeerDisposable = nil
                    self.callIsConferenceDisposable?.dispose()
                    self.callIsConferenceDisposable = nil
                    
                    if let call {
                        self.hasOngoingCall.set(true)
                        setNotificationCall(call)
                        
                        self.callIsConferenceDisposable = (call.conferenceState
                        |> filter { $0 != nil }
                        |> take(1)
                        |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                            guard let self else {
                                return
                            }
                            guard let call = self.call else {
                                return
                            }
                            guard let callController = self.callController, callController.call === call else {
                                if self.callController == nil, call.conferenceStateValue != nil {
                                    self.presentControllerWithCurrentCall()
                                    self.notificationController?.setBlocking(nil)
                                }
                                return
                            }
                            if call.conferenceStateValue != nil {
                                self.presentControllerWithCurrentCall()
                            }
                        })
                        
                        if call.isOutgoing {
                            self.presentControllerWithCurrentCall()
                        } else {
                            if !call.isIntegratedWithCallKit {
                                self.callPeerDisposable?.dispose()
                                self.callPeerDisposable = (call.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: call.peerId))
                                |> deliverOnMainQueue).startStrict(next: { [weak self, weak call] peer in
                                    guard let self, let call, let peer else {
                                        return
                                    }
                                    if self.call !== call {
                                        return
                                    }
                                    
                                    let presentationData = self.currentPresentationData.with { $0 }
                                    self.notificationController?.setBlocking(ChatCallNotificationItem(context: call.context, strings: presentationData.strings, nameDisplayOrder: presentationData.nameDisplayOrder, peer: peer, isVideo: call.isVideo, action: { [weak call] answerAction in
                                        guard let call else {
                                            return
                                        }
                                        if answerAction {
                                            call.answer()
                                        } else {
                                            call.rejectBusy()
                                        }
                                    }))
                                })
                            }
                            
                            self.awaitingCallConnectionDisposable = (call.state
                            |> filter { state in
                                switch state.state {
                                case .ringing:
                                    return false
                                case .terminating, .terminated:
                                    return false
                                default:
                                    return true
                                }
                            }
                            |> take(1)
                            |> deliverOnMainQueue).start(next: { [weak self] _ in
                                guard let self else {
                                    return
                                }
                                self.notificationController?.setBlocking(nil)
                                self.presentControllerWithCurrentCall()
                                
                                self.callPeerDisposable?.dispose()
                                self.callPeerDisposable = nil
                            })
                        }
                    } else {
                        self.callState.set(.single(nil))
                        self.hasOngoingCall.set(false)
                        self.awaitingCallConnectionDisposable?.dispose()
                        self.awaitingCallConnectionDisposable = nil
                        setNotificationCall(nil)
                    }
                }*/
            })
            
            self.groupCallDisposable = (callManager.currentGroupCallSignal
            |> deliverOnMainQueue).start(next: { [weak self] call in
                guard let self else {
                    return
                }
                
                if let call {
                    self.updateCurrentCall(call: .group(call))
                } else if let current = self.currentCall, case .group = current {
                    self.updateCurrentCall(call: nil)
                }
            })
            
            mainWindow.inCallNavigate = { [weak self] in
                guard let self else {
                    return
                }
                if let callController = self.callController {
                    mainWindow.hostView.containerView.endEditing(true)
                    if callController.view.superview == nil {
                        if useFlatModalCallsPresentation(context: callController.call.context) {
                            (mainWindow.viewController as? NavigationController)?.pushViewController(callController)
                        } else {
                            mainWindow.present(callController, on: .calls)
                        }
                    } else {
                        callController.expandFromPipIfPossible()
                    }
                } else if let groupCallController = self.groupCallController {
                    mainWindow.hostView.containerView.endEditing(true)
                    if groupCallController.view.superview == nil {
                        (mainWindow.viewController as? NavigationController)?.pushViewController(groupCallController)
                    }
                } else if let streamController = self.streamController {
                    mainWindow.hostView.containerView.endEditing(true)
                    if streamController.view.superview == nil {
                        (mainWindow.viewController as? NavigationController)?.pushViewController(streamController)
                    }
                }
            }
        } else {
            self.callManager = nil
        }
        
        let immediateHasOngoingCallValue = self.immediateHasOngoingCallValue
        self.hasOngoingCallDisposable = self.hasOngoingCall.get().start(next: { value in
            let _ = immediateHasOngoingCallValue.swap(value)
        })
        
        self.enablePreloads.set(combineLatest(
            self.hasOngoingCall.get(),
            self.hasPreloadBlockingContent.get()
        )
        |> map { hasOngoingCall, hasPreloadBlockingContent -> Bool in
            if hasOngoingCall {
                return false
            }
            if hasPreloadBlockingContent {
                return false
            }
            return true
        })
        
        let _ = managedCleanupAccounts(networkArguments: networkArguments, accountManager: self.accountManager, rootPath: rootPath, auxiliaryMethods: makeTelegramAccountAuxiliaryMethods(uploadInBackground: appDelegate?.uploadInBackround), encryptionParameters: encryptionParameters, runsSimBindDiagnostics: applicationBindings.isMainApp).start()
        
        self.updateNotificationTokensRegistration()
        
        if applicationBindings.isMainApp {
            self.widgetDataContext = WidgetDataContext(basePath: self.basePath, inForeground: self.applicationBindings.applicationInForeground, activeAccounts: self.activeAccountContexts
            |> map { _, accounts, _ in
                return accounts.map { $0.1.account }
            }, presentationData: self.presentationData, appLockContext: self.appLockContext as! AppLockContextImpl)
            
            let enableSpotlight = accountManager.sharedData(keys: Set([ApplicationSpecificSharedDataKeys.intentsSettings]))
            |> map { sharedData -> Bool in
                let intentsSettings: IntentsSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.intentsSettings]?.get(IntentsSettings.self) ?? .defaultSettings
                return intentsSettings.contacts
            }
            |> distinctUntilChanged
            self.spotlightDataContext = SpotlightDataContext(appBasePath: applicationBindings.containerPath, accountManager: accountManager, accounts: combineLatest(enableSpotlight, self.activeAccountContexts
            |> map { _, accounts, _ in
                return accounts.map { _, account, _ in
                    return account.account
                }
            }) |> map { enableSpotlight, accounts in
                if enableSpotlight {
                    return accounts
                } else {
                    return []
                }
            })
        }
        
        if applicationBindings.isMainApp {
            self.removeStaleCallUnlockVideoNotifications()
        }
        
        /*if #available(iOS 13.0, *) {
            let userInterfaceStyle: UIUserInterfaceStyle
            if self.currentPresentationData.with({ $0 }).theme.overallDarkAppearance {
                userInterfaceStyle = .dark
            } else {
                userInterfaceStyle = .light
            }
            if let eventView = self.mainWindow?.hostView.eventView, eventView.overrideUserInterfaceStyle != userInterfaceStyle {
                eventView.overrideUserInterfaceStyle = userInterfaceStyle
            }
        }*/
    }
    
    deinit {
        assertionFailure("SharedAccountContextImpl is not supposed to be deallocated")
        self.registeredNotificationTokensDisposable.dispose()
        self.presentationDataDisposable.dispose()
        self.automaticMediaDownloadSettingsDisposable.dispose()
        self.currentAutodownloadSettingsDisposable.dispose()
        self.inAppNotificationSettingsDisposable?.dispose()
        self.mediaInputSettingsDisposable?.dispose()
        self.mediaDisplaySettingsDisposable?.dispose()
        self.chatSettingsDisposable?.dispose()
        self.stickerSettingsDisposable?.dispose()
        self.callDisposable?.dispose()
        self.groupCallDisposable?.dispose()
        self.callStateDisposable?.dispose()
        self.awaitingCallConnectionDisposable?.dispose()
        self.callPeerDisposable?.dispose()
    }
    
    private var didPerformAccountSettingsImport = false
    private func performAccountSettingsImportIfNecessary() {
        if self.didPerformAccountSettingsImport {
            return
        }
        if let _ = UserDefaults.standard.value(forKey: "didPerformAccountSettingsImport") {
            self.didPerformAccountSettingsImport = true
            return
        }
        UserDefaults.standard.set(true as NSNumber, forKey: "didPerformAccountSettingsImport")
        UserDefaults.standard.synchronize()
        
        if let primary = self.activeAccountsValue?.primary {
            let _ = (primary.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: primary.account.peerId))
            |> deliverOnMainQueue).start(next: { [weak self] peer in
                guard let self, case let .user(user) = peer else {
                    return
                }
                if user.isPremium {
                    let _ = updateMediaDownloadSettingsInteractively(accountManager: self.accountManager, { settings in
                        var settings = settings
                        settings.energyUsageSettings.loopEmoji = true
                        return settings
                    }).start()
                }
            })
        }
        
        self.didPerformAccountSettingsImport = true
    }
    
    private func updateAccountBackupData(account: Account) -> Signal<Never, NoError> {
        return accountBackupData(postbox: account.postbox)
        |> mapToSignal { backupData -> Signal<Never, NoError> in
            guard let backupData = backupData else {
                return .complete()
            }
            return self.accountManager.transaction { transaction -> Void in
                transaction.updateRecord(account.id, { record in
                    guard let record = record else {
                        return nil
                    }
                    var attributes: [TelegramAccountManagerTypes.Attribute] = record.attributes.filter { attribute in
                        if case .backupData = attribute {
                            return false
                        } else {
                            return true
                        }
                    }
                    attributes.append(.backupData(AccountBackupDataAttribute(data: backupData)))
                    return AccountRecord(id: record.id, attributes: attributes, temporarySessionId: record.temporarySessionId)
                })
            }
            |> ignoreValues
        }
    }
    
    private func updateCurrentCall(call: PresentationCurrentCall?) {
        if self.currentCall == call {
            return
        }
        
        if let currentCall = self.currentCall {
            if case .call = currentCall {
                self.callPeerDisposable?.dispose()
                self.callPeerDisposable = nil
                
                self.awaitingCallConnectionDisposable?.dispose()
                self.awaitingCallConnectionDisposable = nil
                
                self.notificationController?.setBlocking(nil)
            }
        }
        
        self.currentCall = call
        
        // The window stays through a 1:1 call's upgrade to a conference; any other change of call ends it.
        if let callPictureInPictureCoordinator = self.callPictureInPictureCoordinator {
            let pictureInPictureCall: CallPictureInPictureCoordinator.Call?
            switch call {
            case let .call(call):
                pictureInPictureCall = .privateCall(call)
            case let .group(groupCall):
                pictureInPictureCall = .videoChat(groupCall)
            case .none:
                pictureInPictureCall = nil
            }
            if let pictureInPictureCall, callPictureInPictureCoordinator.isContinuation(to: pictureInPictureCall) {
                callPictureInPictureCoordinator.updateCall(pictureInPictureCall)
            } else {
                self.callPictureInPictureCoordinator = nil
                callPictureInPictureCoordinator.invalidate()
            }
        }
        
        if case let .call(call) = call {
            self.updateCallUnlockVideoNotification(call: call)
        } else {
            self.updateCallUnlockVideoNotification(call: nil)
        }
        
        let beginDisplayingCallStatusBar = Promise<Void>()
        
        var shouldResetGroupCallOnScreen = true
        
        var transitioningToConferenceCallController: CallController?
        if let call, case let .group(groupCall) = call, case let .conferenceSource(conferenceSource) = groupCall, let callController = self.callController, callController.call === conferenceSource {
            transitioningToConferenceCallController = callController
            if callController.navigationPresentation != .flatModal {
                callController.dismissWithoutAnimation()
            }
            self.callController = nil
            shouldResetGroupCallOnScreen = false
        }
        
        if let callController = self.callController {
            self.callController = nil
            callController.dismiss()
        }
        if let groupCallController = self.groupCallController {
            if case let .group(groupCall) = call, case let .group(groupCall) = groupCall, let conferenceSourceId = groupCall.conferenceSource {
                if case let .conferenceSource(conferenceSource) = groupCallController.call, conferenceSource.internalId == conferenceSourceId {
                    groupCallController.updateCall(call: .group(groupCall))
                    
                    self.updateInCallStatusBarData(hasGroupCallOnScreen: self.hasGroupCallOnScreenValue)
                    
                    return
                }
            }
            
            self.groupCallController = nil
            groupCallController.dismiss()
        }
        if let streamController = self.streamController {
            self.streamController = nil
            streamController.dismiss()
        }
        
        if shouldResetGroupCallOnScreen {
            self.hasGroupCallOnScreenPromise.set(.single(false))
        }
        
        self.callStateDisposable?.dispose()
        self.callStateDisposable = nil
        
        if case let .call(call) = call {
            let callController = CallController(sharedContext: self, account: call.context.account, call: call, easyDebugAccess: !GlobalExperimentalSettings.isAppStoreBuild)
            self.callController = callController
            let thisCallIsOnScreenPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
            let callPictureInPictureCoordinator = CallPictureInPictureCoordinator(sharedContext: self, call: .privateCall(call))
            self.callPictureInPictureCoordinator = callPictureInPictureCoordinator
            callController.pictureInPictureCoordinator = callPictureInPictureCoordinator
            callPictureInPictureCoordinator.restoreScreen = { [weak self, weak callController] completion in
                guard let self, let callController else {
                    completion(false)
                    return
                }
                if callController.window == nil {
                    if useFlatModalCallsPresentation(context: callController.call.context) {
                        (self.mainWindow?.viewController as? NavigationController)?.pushViewController(callController)
                    } else {
                        self.mainWindow?.present(callController, on: .calls)
                    }
                }
                completion(true)
            }
            callController.onViewDidAppear = {
                thisCallIsOnScreenPromise.set(true)
            }
            callController.onViewDidDisappear = {
                thisCallIsOnScreenPromise.set(false)
            }
            
            if call.isOutgoing {
                self.mainWindow?.hostView.containerView.endEditing(true)
                
                thisCallIsOnScreenPromise.set(true)
                self.hasGroupCallOnScreenPromise.set(thisCallIsOnScreenPromise.get())
                
                if useFlatModalCallsPresentation(context: callController.call.context) {
                    (self.mainWindow?.viewController as? NavigationController)?.pushViewController(callController)
                } else {
                    self.mainWindow?.present(callController, on: .calls)
                }
            } else {
                self.hasGroupCallOnScreenPromise.set(thisCallIsOnScreenPromise.get())
                
                if !call.isIntegratedWithCallKit {
                    self.callPeerDisposable = (call.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: call.peerId))
                    |> deliverOnMainQueue).startStrict(next: { [weak self, weak call] peer in
                        guard let self, let call, let peer else {
                            return
                        }
                        if self.currentCall != .call(call) {
                            return
                        }
                        
                        let presentationData = self.currentPresentationData.with({ $0 })
                        self.notificationController?.setBlocking(ChatCallNotificationItem(
                            context: call.context,
                            strings: presentationData.strings,
                            nameDisplayOrder: presentationData.nameDisplayOrder,
                            peer: peer,
                            isVideo: call.isVideo,
                            action: { [weak call] answerAction in
                                guard let call else {
                                    return
                                }
                                if answerAction {
                                    self.notificationController?.setBlocking(nil)
                                    call.answer()
                                } else {
                                    self.notificationController?.setBlocking(nil)
                                    call.rejectBusy()
                                }
                            }
                        ))
                    })
                }
                
                self.awaitingCallConnectionDisposable = (call.state
                |> filter { state in
                    switch state.state {
                    case .ringing:
                        return false
                    case .terminating, .terminated:
                        return false
                    default:
                        return true
                    }
                }
                |> take(1)
                |> deliverOnMainQueue).start(next: { [weak self, weak callController] _ in
                    guard let self, let callController, self.callController === callController else {
                        return
                    }
                    self.notificationController?.setBlocking(nil)
                    
                    self.callPeerDisposable?.dispose()
                    self.callPeerDisposable = nil
                    
                    thisCallIsOnScreenPromise.set(true)
                    if useFlatModalCallsPresentation(context: callController.call.context) {
                        (self.mainWindow?.viewController as? NavigationController)?.pushViewController(callController)
                    } else {
                        self.mainWindow?.present(callController, on: .calls)
                    }
                })
            }
            
            beginDisplayingCallStatusBar.set(call.state
            |> filter { state in
                switch state.state {
                case .ringing:
                    return false
                case .terminating, .terminated:
                    return false
                default:
                    return true
                }
            }
            |> take(1)
            |> map { _ -> Void in
                return Void()
            })
        }
        
        var groupCallIsStream = false
        if case let .group(groupCall) = call, case let .group(value) = groupCall {
            groupCallIsStream = value.isStream
        }
        
        if case let .group(groupCall) = call, !groupCallIsStream {
            // A group call joined as one gets its window here; a 1:1 call that became this one keeps its own (above).
            if self.callPictureInPictureCoordinator == nil {
                self.callPictureInPictureCoordinator = CallPictureInPictureCoordinator(sharedContext: self, call: .videoChat(groupCall))
            }
            let groupCallPictureInPictureCoordinator = self.callPictureInPictureCoordinator
            
            let _ = (makeVoiceChatControllerInitialData(sharedContext: self, accountContext: groupCall.accountContext, call: groupCall)
            |> deliverOnMainQueue).start(next: { [weak self, weak transitioningToConferenceCallController] initialData in
                guard let self else {
                    return
                }
                guard let navigationController = self.mainWindow?.viewController as? NavigationController else {
                    return
                }
                
                let thisCallIsOnScreenPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
                
                // A 1:1 call whose screen is not up (closed in the app) became a conference while its window is open:
                // the group screen is not pushed over the window, whose return button opens it.
                var isTransitioningScreenInStack = false
                if let transitioningToConferenceCallController {
                    isTransitioningScreenInStack = navigationController.viewControllers.contains(where: { $0 === transitioningToConferenceCallController })
                }
                let holdsGroupScreenBack = !isTransitioningScreenInStack && groupCallPictureInPictureCoordinator?.allowsGroupScreenPushOnUpgrade == false
                if holdsGroupScreenBack {
                    Logger.shared.log("CallPiP", "the call became a conference while the window is open: the group screen is not pushed")
                }
                
                let groupCallController = makeVoiceChatController(sharedContext: self, accountContext: groupCall.accountContext, call: groupCall, initialData: initialData, sourceCallController: holdsGroupScreenBack ? nil : transitioningToConferenceCallController)
                groupCallController.onViewDidAppear = {
                    thisCallIsOnScreenPromise.set(true)
                }
                groupCallController.onViewDidDisappear = {
                    thisCallIsOnScreenPromise.set(false)
                }
                groupCallController.navigationPresentation = .flatModal
                groupCallController.parentNavigationController = navigationController
                self.groupCallController = groupCallController
                
                if let groupCallPictureInPictureCoordinator, self.callPictureInPictureCoordinator === groupCallPictureInPictureCoordinator {
                    groupCallController.pictureInPictureCoordinator = groupCallPictureInPictureCoordinator
                    groupCallPictureInPictureCoordinator.restoreScreen = { [weak self, weak groupCallController] completion in
                        guard let self, let groupCallController else {
                            completion(false)
                            return
                        }
                        if groupCallController.view.superview == nil {
                            (self.mainWindow?.viewController as? NavigationController)?.pushViewController(groupCallController)
                        }
                        completion(true)
                    }
                }
                
                if !holdsGroupScreenBack {
                    self.mainWindow?.hostView.containerView.endEditing(true)
                }
                
                // Held back, the group screen is not on screen, so the status bar shows the call.
                thisCallIsOnScreenPromise.set(!holdsGroupScreenBack)
                self.hasGroupCallOnScreenPromise.set(thisCallIsOnScreenPromise.get())
                beginDisplayingCallStatusBar.set(.single(Void()))
                
                if let transitioningToConferenceCallController {
                    transitioningToConferenceCallController.onViewDidAppear = nil
                    transitioningToConferenceCallController.onViewDidDisappear = nil
                    // The window belongs to the group screen now: the 1:1 screen leaving must not report to it.
                    transitioningToConferenceCallController.pictureInPictureCoordinator = nil
                }
                
                if holdsGroupScreenBack {
                    // Pushed by the window's return button (`restoreScreen`).
                } else if let transitioningToConferenceCallController {
                    var viewControllers = navigationController.viewControllers
                    if let index = viewControllers.firstIndex(where: { $0 === transitioningToConferenceCallController }) {
                        viewControllers.insert(groupCallController, at: index)
                        navigationController.setViewControllers(viewControllers, animated: false)
                        #if DEBUG
                        assert(viewControllers[index + 1] === transitioningToConferenceCallController)
                        #endif
                        viewControllers.removeAll(where: { $0 === transitioningToConferenceCallController })
                        navigationController.setViewControllers(viewControllers, animated: false)
                    } else {
                        navigationController.pushViewController(groupCallController)
                    }
                } else {
                    navigationController.pushViewController(groupCallController)
                }
            })
        }
        
        if case let .group(groupCall) = call, case let .group(group) = groupCall, groupCallIsStream {
            if let navigationController = self.mainWindow?.viewController as? NavigationController {
                let streamController = MediaStreamComponentController(call: group)
                streamController.navigationPresentation = .flatModal
                streamController.parentNavigationController = navigationController
                
                let thisCallIsOnScreenPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
                streamController.onViewDidAppear = {
                    thisCallIsOnScreenPromise.set(true)
                }
                streamController.onViewDidDisappear = {
                    thisCallIsOnScreenPromise.set(false)
                }
                
                self.streamController = streamController
                
                self.mainWindow?.hostView.containerView.endEditing(true)
                
                thisCallIsOnScreenPromise.set(true)
                self.hasGroupCallOnScreenPromise.set(thisCallIsOnScreenPromise.get())
                beginDisplayingCallStatusBar.set(.single(Void()))
                
                navigationController.pushViewController(streamController)
            }
        }
        
        if self.currentCall != nil {
            self.callStateDisposable = (combineLatest(queue: .mainQueue(),
                self.hasGroupCallOnScreenPromise.get(),
                beginDisplayingCallStatusBar.get()
            )
            |> deliverOnMainQueue).startStrict(next: { [weak self] hasGroupCallOnScreen, _ in
                guard let self else {
                    return
                }
                self.hasGroupCallOnScreenValue = hasGroupCallOnScreen
                self.updateInCallStatusBarData(hasGroupCallOnScreen: hasGroupCallOnScreen)
            })
        } else {
            self.hasGroupCallOnScreenValue = false
            self.currentCallStatusBarNode = nil
            if let navigationController = self.mainWindow?.viewController as? NavigationController {
                navigationController.setForceInCallStatusBar(nil)
            }
        }
    }
    
    private func updateInCallStatusBarData(hasGroupCallOnScreen: Bool) {
        var statusBarContent: CallStatusBarNodeImpl.Content?
        if !hasGroupCallOnScreen, let currentCall = self.currentCall {
            switch currentCall {
            case let .call(call):
                statusBarContent = .call(self, call.context.account, call)
            case let .group(groupCall):
                switch groupCall {
                case let .conferenceSource(conferenceSource):
                    statusBarContent = .call(self, conferenceSource.context.account, conferenceSource)
                case let .group(groupCall):
                    statusBarContent = .groupCall(self, groupCall.account, groupCall)
                }
            }
        }
        
        var resolvedCallStatusBarNode: CallStatusBarNodeImpl?
        if let statusBarContent {
            if let current = self.currentCallStatusBarNode {
                resolvedCallStatusBarNode = current
            } else {
                resolvedCallStatusBarNode = CallStatusBarNodeImpl()
                self.currentCallStatusBarNode = resolvedCallStatusBarNode
            }
            resolvedCallStatusBarNode?.update(content: statusBarContent)
        } else {
            self.currentCallStatusBarNode = nil
        }
        
        if let navigationController = self.mainWindow?.viewController as? NavigationController {
            navigationController.setForceInCallStatusBar(resolvedCallStatusBarNode)
        }
    }
    
    private func updateCallUnlockVideoNotification(call: PresentationCall?) {
        self.callUnlockVideoNotificationDisposable?.dispose()
        self.callUnlockVideoNotificationDisposable = nil
        self.callUnlockVideoNotificationTimer?.invalidate()
        self.callUnlockVideoNotificationTimer = nil
        if let state = self.callUnlockVideoNotificationState, case .shown = state.phase, let internalId = self.callUnlockVideoNotificationInternalId {
            self.removeCallUnlockVideoNotification(internalId: internalId)
        }
        self.callUnlockVideoNotificationState = nil
        self.callUnlockVideoNotificationInternalId = nil
        
        guard let call else {
            return
        }
        let state = CallUnlockVideoNotificationState(isOutgoing: call.isOutgoing, isIntegratedWithCallKit: call.isIntegratedWithCallKit, isVideo: call.isVideo)
        if case .finished = state.phase {
            return
        }
        self.callUnlockVideoNotificationState = state
        self.callUnlockVideoNotificationInternalId = call.internalId
        
        self.callUnlockVideoNotificationDisposable = (combineLatest(queue: .mainQueue(),
            call.state,
            self.applicationBindings.applicationInForeground
        )).startStrict(next: { [weak self] callState, applicationInForeground in
            self?.updateCallUnlockVideoNotificationState { state in
                state.update(callState: callState.state, applicationInForeground: applicationInForeground)
            }
        })
    }
    
    private func updateCallUnlockVideoNotificationState(_ f: (inout CallUnlockVideoNotificationState) -> Void) {
        guard var state = self.callUnlockVideoNotificationState, let internalId = self.callUnlockVideoNotificationInternalId else {
            return
        }
        let previousPhase = state.phase
        f(&state)
        self.callUnlockVideoNotificationState = state
        if state.phase == previousPhase {
            return
        }
        
        switch state.phase {
        case .awaitingAnswer:
            break
        case .pending:
            let timer = SwiftSignalKit.Timer(timeout: CallUnlockVideoNotificationState.postDelay, repeat: false, completion: { [weak self] in
                self?.updateCallUnlockVideoNotificationState { state in
                    state.postDelayElapsed()
                }
            }, queue: Queue.mainQueue())
            self.callUnlockVideoNotificationTimer = timer
            timer.start()
        case .shown:
            self.callUnlockVideoNotificationTimer = nil
            self.postCallUnlockVideoNotification(internalId: internalId)
        case .finished:
            self.callUnlockVideoNotificationTimer?.invalidate()
            self.callUnlockVideoNotificationTimer = nil
            if case .shown = previousPhase {
                self.removeCallUnlockVideoNotification(internalId: internalId)
            }
        }
    }
    
    private func postCallUnlockVideoNotification(internalId: CallSessionInternalId) {
        let identifier = CallUnlockVideoNotificationState.identifier(internalId: internalId)
        let strings = self.currentPresentationData.with({ $0 }).strings
        let text = UIDevice.current.userInterfaceIdiom == .pad ? strings.Call_UnlockToSeeVideoNotificationPad : strings.Call_UnlockToSeeVideoNotification
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings(completionHandler: { [weak self] settings in
            Queue.mainQueue().async {
                guard let self, self.callUnlockVideoNotificationInternalId == internalId, let state = self.callUnlockVideoNotificationState, case .shown = state.phase else {
                    return
                }
                switch settings.authorizationStatus {
                case .authorized, .provisional:
                    break
                default:
                    return
                }
                
                // No sound: the call is already in progress.
                let content = UNMutableNotificationContent()
                content.body = text
                content.userInfo = [CallUnlockVideoNotificationState.userInfoKey: internalId.uuidString]
                content.categoryIdentifier = CallUnlockVideoNotificationState.categoryIdentifier
                
                Logger.shared.log("SharedAccountContext", "adding call unlock video notification \(internalId)")
                center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil), withCompletionHandler: { error in
                    if let error {
                        Logger.shared.log("SharedAccountContext", "error adding call unlock video notification \(internalId), error: \(String(describing: error))")
                    }
                })
            }
        })
    }
    
    private func removeCallUnlockVideoNotification(internalId: CallSessionInternalId) {
        let identifier = CallUnlockVideoNotificationState.identifier(internalId: internalId)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }
    
    /// A notification whose call ended while the app was not running (terminated or crashed during the call) stays in
    /// Notification Center, since nothing that would take it down is alive any more; launching removes it. The current
    /// call's own is kept, should it already be up.
    private func removeStaleCallUnlockVideoNotifications() {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications(completionHandler: { [weak self] notifications in
            let identifiers = notifications.map(\.request).filter({ $0.content.userInfo[CallUnlockVideoNotificationState.userInfoKey] != nil }).map(\.identifier)
            if identifiers.isEmpty {
                return
            }
            Queue.mainQueue().async {
                guard let self else {
                    return
                }
                let currentIdentifier = self.callUnlockVideoNotificationInternalId.flatMap(CallUnlockVideoNotificationState.identifier(internalId:))
                let staleIdentifiers = identifiers.filter({ $0 != currentIdentifier })
                if !staleIdentifiers.isEmpty {
                    Logger.shared.log("SharedAccountContext", "removing \(staleIdentifiers.count) stale call unlock video notifications")
                    center.removeDeliveredNotifications(withIdentifiers: staleIdentifiers)
                }
            }
        })
    }
    
    private func presentControllerWithCurrentCall() {
        /*guard let call = self.call else {
            return
        }
        
        if call.conferenceStateValue != nil {
            if let groupCallController = self.groupCallController {
                if groupCallController.call == call.conferenceCall.flatMap(VideoChatCall.group) || groupCallController.call == .conferenceSource(call) {
                    return
                }
                groupCallController.dismiss(closing: true, manual: false)
                self.groupCallController = nil
            }
            var transitioniongCallController: CallController?
            if let callController = self.callController {
                transitioniongCallController = callController
                if callController.navigationPresentation != .flatModal {
                    callController.dismissWithoutAnimation()
                }
                self.callController = nil
            }
            
            let groupCall: VideoChatCall
            if let conferenceCall = call.conferenceCall, case .ready = call.conferenceStateValue {
                groupCall = .group(conferenceCall)
            } else {
                groupCall = .conferenceSource(call)
            }
            let _ = (makeVoiceChatControllerInitialData(sharedContext: self, accountContext: call.context, call: groupCall)
            |> deliverOnMainQueue).start(next: { [weak self, weak transitioniongCallController] initialData in
                guard let self else {
                    return
                }
                guard let navigationController = self.mainWindow?.viewController as? NavigationController else {
                    return
                }
                guard let call = self.call else {
                    return
                }
                
                let groupCall: VideoChatCall
                if let conferenceCall = call.conferenceCall, case .ready = call.conferenceStateValue {
                    groupCall = .group(conferenceCall)
                } else {
                    groupCall = .conferenceSource(call)
                }
                
                let groupCallController = makeVoiceChatController(sharedContext: self, accountContext: call.context, call: groupCall, initialData: initialData, sourceCallController: transitioniongCallController)
                groupCallController.onViewDidAppear = { [weak self] in
                    if let self {
                        self.hasGroupCallOnScreenPromise.set(true)
                    }
                }
                groupCallController.onViewDidDisappear = { [weak self] in
                    if let self {
                        self.hasGroupCallOnScreenPromise.set(false)
                    }
                }
                groupCallController.navigationPresentation = .flatModal
                groupCallController.parentNavigationController = navigationController
                self.groupCallController = groupCallController
                
                transitioniongCallController?.onViewDidAppear = nil
                transitioniongCallController?.onViewDidDisappear = nil
                
                self.hasGroupCallOnScreenPromise.set(true)
                if let transitioniongCallController, let navigationController = transitioniongCallController.navigationController as? NavigationController {
                    var viewControllers = navigationController.viewControllers
                    if let index = viewControllers.firstIndex(where: { $0 === transitioniongCallController }) {
                        viewControllers.insert(groupCallController, at: index)
                        navigationController.setViewControllers(viewControllers, animated: false)
                        viewControllers.remove(at: index + 1)
                        navigationController.setViewControllers(viewControllers, animated: false)
                    } else {
                        navigationController.pushViewController(groupCallController)
                    }
                } else {
                    navigationController.pushViewController(groupCallController)
                }
            })
        } else {
            if let currentCallController = self.callController {
                if currentCallController.call === call {
                    self.navigateToCurrentCall()
                    return
                } else {
                    self.callController = nil
                    currentCallController.dismiss()
                }
            }
            
            self.mainWindow?.hostView.containerView.endEditing(true)
            let callController = CallController(sharedContext: self, account: call.context.account, call: call, easyDebugAccess: !GlobalExperimentalSettings.isAppStoreBuild)
            self.callController = callController
            let callPictureInPictureCoordinator = CallPictureInPictureCoordinator(sharedContext: self, call: .privateCall(call))
            self.callPictureInPictureCoordinator = callPictureInPictureCoordinator
            callController.pictureInPictureCoordinator = callPictureInPictureCoordinator
            callPictureInPictureCoordinator.restoreScreen = { [weak self, weak callController] completion in
                guard let self, let callController else {
                    completion(false)
                    return
                }
                if callController.window == nil {
                    if useFlatModalCallsPresentation(context: callController.call.context) {
                        (self.mainWindow?.viewController as? NavigationController)?.pushViewController(callController)
                    } else {
                        self.mainWindow?.present(callController, on: .calls)
                    }
                }
                completion(true)
            }
            callController.onViewDidAppear = { [weak self] in
                if let self {
                    self.hasGroupCallOnScreenPromise.set(true)
                }
            }
            callController.onViewDidDisappear = { [weak self] in
                if let self {
                    self.hasGroupCallOnScreenPromise.set(false)
                }
            }
            if useFlatModalCallsPresentation(context: callController.call.context) {
                self.hasGroupCallOnScreenPromise.set(true)
                (self.mainWindow?.viewController as? NavigationController)?.pushViewController(callController)
            } else {
                self.mainWindow?.present(callController, on: .calls)
            }
        }*/
    }
    
    public func updateNotificationTokensRegistration() {
        let sandbox: Bool
        #if DEBUG
        sandbox = true
        #else
        sandbox = false
        #endif
        
        let settings = self.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.inAppNotificationSettings])
        |> map { sharedData -> (allAccounts: Bool, includeMuted: Bool) in
            let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.inAppNotificationSettings]?.get(InAppNotificationSettings.self) ?? InAppNotificationSettings.defaultSettings
            return (settings.displayNotificationsFromAllAccounts, false)
        }
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            if lhs.allAccounts != rhs.allAccounts {
                return false
            }
            if lhs.includeMuted != rhs.includeMuted {
                return false
            }
            return true
        })
        
        let updatedApsToken = self.apsNotificationToken |> distinctUntilChanged(isEqual: { $0 == $1 })
        self.registeredNotificationTokensDisposable.set((combineLatest(
            queue: .mainQueue(),
            settings,
            self.activeAccountContexts,
            updatedApsToken
        )
        |> mapToSignal { settings, activeAccountsAndInfo, apsNotificationToken -> Signal<(Bool, Data?), NoError> in
            let (primary, activeAccounts, _) = activeAccountsAndInfo
            var appliedApsList: [Signal<Bool?, NoError>] = []
            var appliedVoipList: [Signal<Never, NoError>] = []
            var activeProductionUserIds = activeAccounts.map({ $0.1 }).filter({ !$0.account.testingEnvironment }).map({ $0.account.peerId.id })
            var activeTestingUserIds = activeAccounts.map({ $0.1 }).filter({ $0.account.testingEnvironment }).map({ $0.account.peerId.id })
            
            let allProductionUserIds = activeProductionUserIds
            let allTestingUserIds = activeTestingUserIds
            
            if !settings.allAccounts {
                if let primary = primary {
                    if !primary.account.testingEnvironment {
                        activeProductionUserIds = [primary.account.peerId.id]
                        activeTestingUserIds = []
                    } else {
                        activeProductionUserIds = []
                        activeTestingUserIds = [primary.account.peerId.id]
                    }
                } else {
                    activeProductionUserIds = []
                    activeTestingUserIds = []
                }
            }
            
            for (_, account, _) in activeAccounts {
                let appliedAps: Signal<Bool, NoError>
                let appliedVoip: Signal<Never, NoError>
                
                if !activeProductionUserIds.contains(account.account.peerId.id) && !activeTestingUserIds.contains(account.account.peerId.id) {
                    if let apsNotificationToken {
                        appliedAps = account.engine.accountData.unregisterNotificationToken(token: apsNotificationToken, type: .aps(encrypt: false), otherAccountUserIds: (account.account.testingEnvironment ? allTestingUserIds : allProductionUserIds).filter({ $0 != account.account.peerId.id }))
                        |> map { _ -> Bool in
                        }
                        |> then(.single(true))
                    } else {
                        appliedAps = .single(true)
                    }
                    
                    appliedVoip = self.voipNotificationToken
                    |> distinctUntilChanged(isEqual: { $0 == $1 })
                    |> mapToSignal { token -> Signal<Never, NoError> in
                        guard let token = token else {
                            return .complete()
                        }
                        return account.engine.accountData.unregisterNotificationToken(token: token, type: .voip, otherAccountUserIds: (account.account.testingEnvironment ? allTestingUserIds : allProductionUserIds).filter({ $0 != account.account.peerId.id }))
                    }
                } else {
                    if let apsNotificationToken {
                        appliedAps = account.engine.accountData.registerNotificationToken(token: apsNotificationToken, type: .aps(encrypt: true), sandbox: sandbox, otherAccountUserIds: (account.account.testingEnvironment ? activeTestingUserIds : activeProductionUserIds).filter({ $0 != account.account.peerId.id }), excludeMutedChats: !settings.includeMuted)
                    } else {
                        appliedAps = .single(true)
                    }
                    appliedVoip = self.voipNotificationToken
                    |> distinctUntilChanged(isEqual: { $0 == $1 })
                    |> mapToSignal { token -> Signal<Never, NoError> in
                        guard let token = token else {
                            return .complete()
                        }
                        return account.engine.accountData.registerNotificationToken(token: token, type: .voip, sandbox: sandbox, otherAccountUserIds: (account.account.testingEnvironment ? activeTestingUserIds : activeProductionUserIds).filter({ $0 != account.account.peerId.id }), excludeMutedChats: !settings.includeMuted)
                        |> ignoreValues
                    }
                }
                
                appliedApsList.append(Signal<Bool?, NoError>.single(nil) |> then(appliedAps |> map(Optional.init)))
                appliedVoipList.append(appliedVoip)
            }
            
            let allApsSuccess = combineLatest(appliedApsList)
            |> map { values -> Bool in
                return !values.contains(false)
            }
            
            let allVoipSuccess = combineLatest(appliedVoipList)
            
            return combineLatest(
                allApsSuccess,
                Signal<Void, NoError>.single(Void())
                |> then(
                    allVoipSuccess
                    |> map { _ -> Void in
                        return Void()
                    }
                )
            )
            |> map { allApsSuccess, _ -> (Bool, Data?) in
                return (allApsSuccess, apsNotificationToken)
            }
        }
        |> deliverOnMainQueue).start(next: { [weak self] allApsSuccess, apsToken in
            guard let self, let appDelegate = self.appDelegate else {
                return
            }
            if !allApsSuccess {
                if self.invalidatedApsToken != apsToken {
                    self.invalidatedApsToken = apsToken
                    
                    appDelegate.requestNotificationTokenInvalidation()
                }
            }
        }))
    }
    
    public func beginNewAuth(testingEnvironment: Bool) {
        let _ = self.accountManager.transaction({ transaction -> Void in
            let _ = transaction.createAuth([.environment(AccountEnvironmentAttribute(environment: testingEnvironment ? .test : .production))])
        }).start()
    }
    
    public func switchToAccount(id: AccountRecordId, fromSettingsController settingsController: ViewController? = nil, withChatListController chatListController: ViewController? = nil) {
        if self.activeAccountsValue?.primary?.account.id == id {
            return
        }
        
        assert(Queue.mainQueue().isCurrent())
        var chatsBadge: String?
        var chatsBadgeAccessibilityValue: String?
        if let rootController = self.mainWindow?.viewController as? TelegramRootController {
            if let tabsController = rootController.viewControllers.first as? TabBarController {
                for controller in tabsController.controllers {
                    if let controller = controller as? ChatListController {
                        chatsBadge = controller.tabBarItem.badgeValue
                        chatsBadgeAccessibilityValue = controller.tabBarItem.accessibilityValue
                    }
                }
                
                if let chatListController = chatListController {
                    if let index = tabsController.controllers.firstIndex(where: { $0 is ChatListController }) {
                        var controllers = tabsController.controllers
                        controllers[index] = chatListController
                        tabsController.setControllers(controllers, selectedIndex: index)
                    }
                }
            }
        }
        self.switchingData = (settingsController as? (ViewController & SettingsController), chatListController as? ChatListController, chatsBadge, chatsBadgeAccessibilityValue)
        
        let _ = self.accountManager.transaction({ transaction -> Bool in
            if transaction.getCurrent()?.0 != id {
                transaction.setCurrentId(id)
                return true
            } else {
                return false
            }
        }).start(next: { value in
            if !value {
                self.switchingData = (nil, nil, nil, nil)
            }
        })
    }
    
    public func openSearch(filter: ChatListSearchFilter, query: String?) {
        if let rootController = self.mainWindow?.viewController as? TelegramRootController {
            rootController.openChatsController(activateSearch: true, filter: filter, query: query)
        }
    }
    
    public func navigateToChat(accountId: AccountRecordId, peerId: EnginePeer.Id, messageId: EngineMessage.Id?) {
        self.navigateToChatImpl(accountId, peerId, messageId, true)
    }
    
    public func messageFromPreloadedChatHistoryViewForLocation(id: EngineMessage.Id, location: ChatHistoryLocationInput, context: AccountContext, chatLocation: ChatLocation, subject: ChatControllerSubject?, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>, tag: EngineHistoryViewInputTag?) -> Signal<(EngineMessage.Index?, Bool), NoError> {
        let historyView = preloadedChatHistoryViewForLocation(location, context: context, chatLocation: chatLocation, subject: subject, chatLocationContextHolder: chatLocationContextHolder, fixedCombinedReadStates: nil, tag: tag, additionalData: [])
        return historyView
        |> mapToSignal { historyView -> Signal<(EngineMessage.Index?, Bool), NoError> in
            switch historyView {
            case .Loading:
                return .single((nil, true))
            case let .HistoryView(view, _, _, _, _, _, _):
                for entry in view.entries {
                    if entry.message.id == id {
                        return .single((entry.message.index, false))
                    }
                }
                return .single((nil, false))
            }
        }
        |> take(until: { index in
            return SignalTakeAction(passthrough: true, complete: !index.1)
        })
    }
    
    public func makeOverlayAudioPlayerController(context: AccountContext, chatLocation: ChatLocation, type: MediaManagerPlayerType, initialMessageId: EngineMessage.Id, initialOrder: MusicPlaybackSettingsOrder, playlistLocation: SharedMediaPlaylistLocation?, parentNavigationController: NavigationController?) -> ViewController & OverlayAudioPlayerController {
        return OverlayAudioPlayerControllerImpl(context: context, chatLocation: chatLocation, type: type, initialMessageId: initialMessageId, initialOrder: initialOrder, playlistLocation: playlistLocation, parentNavigationController: parentNavigationController)
    }
    
    public func makeTempAccountContext(account: Account) -> AccountContext {
        return AccountContextImpl(sharedContext: self, account: account, limitsConfiguration: .defaultValue, contentSettings: .default, appConfiguration: .defaultValue, availableReplyColors: EngineAvailableColorOptions(hash: 0, options: []), availableProfileColors: EngineAvailableColorOptions(hash: 0, options: []), temp: true)
    }
    
    public func openChatMessage(_ params: OpenChatMessageParams) -> Bool {
        return openChatMessageImpl(params)
    }
    
    public func navigateToCurrentCall() {
        guard let mainWindow = self.mainWindow else {
            return
        }
        if let callController = self.callController {
            if callController.isNodeLoaded && callController.view.superview == nil {
                mainWindow.hostView.containerView.endEditing(true)
                
                if useFlatModalCallsPresentation(context: callController.call.context) {
                    (mainWindow.viewController as? NavigationController)?.pushViewController(callController)
                } else {
                    mainWindow.present(callController, on: .calls)
                }
            }
        } else if let groupCallController = self.groupCallController {
            // Not loaded: held back when the call became a conference under an open window, never pushed yet.
            if !groupCallController.isNodeLoaded || groupCallController.view.superview == nil {
                mainWindow.hostView.containerView.endEditing(true)
                (mainWindow.viewController as? NavigationController)?.pushViewController(groupCallController)
            }
        } else if let streamController = self.streamController {
            if streamController.isNodeLoaded && streamController.view.superview == nil {
                mainWindow.hostView.containerView.endEditing(true)
                (mainWindow.viewController as? NavigationController)?.pushViewController(streamController)
            }
        }
    }
    
    public func accountUserInterfaceInUse(_ id: AccountRecordId) -> Signal<Bool, NoError> {
        return Signal { subscriber in
            let context: AccountUserInterfaceInUseContext
            if let current = self.accountUserInterfaceInUseContexts[id] {
                context = current
            } else {
                context = AccountUserInterfaceInUseContext()
                self.accountUserInterfaceInUseContexts[id] = context
            }
            
            subscriber.putNext(!context.tokens.isEmpty)
            let index = context.subscribers.add({ value in
                subscriber.putNext(value)
            })
            
            return ActionDisposable { [weak context] in
                Queue.mainQueue().async {
                    if let current = self.accountUserInterfaceInUseContexts[id], current === context {
                        current.subscribers.remove(index)
                        if current.isEmpty {
                            self.accountUserInterfaceInUseContexts.removeValue(forKey: id)
                        }
                    }
                }
            }
        }
        |> runOn(Queue.mainQueue())
    }
    
    public func setAccountUserInterfaceInUse(_ id: AccountRecordId) -> Disposable {
        assert(Queue.mainQueue().isCurrent())
        let context: AccountUserInterfaceInUseContext
        if let current = self.accountUserInterfaceInUseContexts[id] {
            context = current
        } else {
            context = AccountUserInterfaceInUseContext()
            self.accountUserInterfaceInUseContexts[id] = context
        }
        
        let wasEmpty = context.tokens.isEmpty
        let index = context.tokens.add(Void())
        if wasEmpty {
            for f in context.subscribers.copyItems() {
                f(true)
            }
        }
        
        return ActionDisposable { [weak context] in
            Queue.mainQueue().async {
                if let current = self.accountUserInterfaceInUseContexts[id], current === context {
                    let wasEmpty = current.tokens.isEmpty
                    current.tokens.remove(index)
                    if current.tokens.isEmpty && !wasEmpty {
                        for f in current.subscribers.copyItems() {
                            f(false)
                        }
                    }
                    if current.isEmpty {
                        self.accountUserInterfaceInUseContexts.removeValue(forKey: id)
                    }
                }
            }
        }
    }
    
    public func handleTextLinkAction(context: AccountContext, peerId: EnginePeer.Id?, navigateDisposable: MetaDisposable, controller: ViewController, action: TextLinkItemActionType, itemLink: TextLinkItem, sourceView: UIView?, sourceRect: CGRect?) {
        handleTextLinkActionImpl(context: context, peerId: peerId, navigateDisposable: navigateDisposable, controller: controller, action: action, itemLink: itemLink, sourceView: sourceView, sourceRect: sourceRect)
    }
    
    @MainActor
    public func makePeerInfoController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peer: EnginePeer, mode: PeerInfoControllerMode, avatarInitiallyExpanded: Bool, fromChat: Bool, requestsContext: PeerInvitationImportersContext?) async -> ViewController? {
        switch profileScreenRoute(context: context, peer: peer) {
        case .today:
            return self.immediatePeerInfoController(context: context, updatedPresentationData: updatedPresentationData, peer: peer, mode: mode, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: fromChat, requestsContext: requestsContext)
        case .v2IfBotWidgetPage:
            if !(await botProfileIsWidgetPage(context: context, botId: peer.id)) {
                return self.immediatePeerInfoController(context: context, updatedPresentationData: updatedPresentationData, peer: peer, mode: mode, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: fromChat, requestsContext: requestsContext)
            }
        case .v2:
            break
        }
        // A community has no profile.
        guard let entry = profileEntryForPeer(context: context, peer: peer, mode: mode) else {
            return nil
        }
        return await self.profileScreenAfterLoading(context: context, updatedPresentationData: updatedPresentationData, peer: peer, entry: entry, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: fromChat, requestsContext: requestsContext, isCurrent: { true })
    }

    public func peerHasInfoController(_ peer: EnginePeer) -> Bool {
        return profilePeerHasInfoScreen(peer)
    }

    @MainActor
    public func pushPeerInfoController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peer: EnginePeer, mode: PeerInfoControllerMode, avatarInitiallyExpanded: Bool, fromChat: Bool, requestsContext: PeerInvitationImportersContext?, source: ViewController?, push: @escaping (ViewController) -> Void) {
        // Only the latest open runs (the async opening): today's pending push blocked touches while it waited, the async
        // wait doesn't, so a double tap starts two opens. The token does the work: the previous open's is no longer
        // current, so it builds no screen once its data is read, and pushes nothing. Cancelling its task changes nothing
        // today (the local read doesn't check for cancellation); it is kept for anything that will.
        self.profileOpenTask?.cancel()
        self.profileOpenTask = nil
        let token = self.profileOpenGate.begin()
        let route = profileScreenRoute(context: context, peer: peer)
        if case .today = route {
            // Today's screen is built and pushed in this turn, with today's timing; an open in flight is superseded.
            if let controller = self.immediatePeerInfoController(context: context, updatedPresentationData: updatedPresentationData, peer: peer, mode: mode, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: fromChat, requestsContext: requestsContext) {
                push(controller)
            }
            return
        }
        // A community has no profile; an open in flight is superseded all the same.
        guard let entry = profileEntryForPeer(context: context, peer: peer, mode: mode) else {
            return
        }
        let hasSource = source != nil
        self.profileOpenTask = Task { @MainActor [weak source] in
            let controller: ViewController?
            if case .v2IfBotWidgetPage = route, !(await botProfileIsWidgetPage(context: context, botId: peer.id)) {
                // A bot without a widget page, with today's screen chosen: today's screen, once its cached full user is read.
                guard self.profileOpenGate.isCurrent(token) else {
                    return
                }
                controller = self.immediatePeerInfoController(context: context, updatedPresentationData: updatedPresentationData, peer: peer, mode: mode, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: fromChat, requestsContext: requestsContext)
            } else {
                controller = await self.profileScreenAfterLoading(context: context, updatedPresentationData: updatedPresentationData, peer: peer, entry: entry, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: fromChat, requestsContext: requestsContext, isCurrent: {
                    return self.profileOpenGate.isCurrent(token)
                })
            }
            guard let controller, self.profileOpenGate.isCurrent(token) else {
                return
            }
            // No push onto a screen the user has left during the wait. The navigation container attaches a controller's
            // node, not its `view`, so the node's view is what is in a window.
            if hasSource {
                guard let source, source.isNodeLoaded, source.displayNode.view.window != nil else {
                    return
                }
            }
            push(controller)
        }
    }

    /// Today's screen (`PeerInfoScreenImpl`) when the route chooses it (`profileScreenRoute`), built at once as before v2.
    private func immediatePeerInfoController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peer: EnginePeer, mode: PeerInfoControllerMode, avatarInitiallyExpanded: Bool, isOpenedFromChat: Bool, requestsContext: PeerInvitationImportersContext?) -> ViewController? {
        let controller = peerInfoControllerImpl(context: context, updatedPresentationData: updatedPresentationData, peer: peer, mode: mode, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: isOpenedFromChat, requestsContext: requestsContext)
        controller?.navigationPresentation = .modalInLargeLayout
        return controller
    }

    /// The profile once its local data is read (`ProfileScreen`'s async init). `isCurrent`, asked then, false
    /// builds no screen.
    @MainActor
    private func profileScreenAfterLoading(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peer: EnginePeer, entry: ProfileEntry, avatarInitiallyExpanded: Bool, isOpenedFromChat: Bool, requestsContext: PeerInvitationImportersContext?, isCurrent: () -> Bool) async -> ViewController? {
        let controller = await ProfileScreen(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, entry: entry, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: isOpenedFromChat, requestsContext: requestsContext, isCurrent: isCurrent)
        controller?.navigationPresentation = .modalInLargeLayout
        return controller
    }
    
    public func makeChannelAdminController(context: AccountContext, peerId: EnginePeer.Id, adminId: EnginePeer.Id, initialParticipant: ChannelParticipant) -> ViewController? {
        let controller = channelAdminController(context: context, peerId: peerId, adminId: adminId, initialParticipant: initialParticipant, updated: { _ in }, upgradedToSupergroup: { _, _ in }, transferedOwnership: { _ in })
        return controller
    }
    
    public func makeDebugSettingsController(context: AccountContext?) -> ViewController? {
        let controller = debugController(sharedContext: self, context: context)
        return controller
    }
    
    public func openCreateGroupCallUI(context: AccountContext, peerIds: [EnginePeer.Id], parentController: ViewController) {
        let _ = (context.engine.data.get(
            EngineDataList(peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))
        )
        |> deliverOnMainQueue).startStandalone(next: { [weak parentController] peers in
            guard let parentController else {
                return
            }
            
            let peers = peers.compactMap({ $0 })
            
            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
            let controller = context.sharedContext.makeContactMultiselectionController(ContactMultiselectionControllerParams(
                context: context,
                title: presentationData.strings.Calls_NewCall,
                mode: .groupCreation(isCall: true),
                options: .single([]),
                filters: [.excludeSelf],
                onlyWriteable: true,
                isGroupInvitation: false,
                isPeerEnabled: nil,
                attemptDisabledItemSelection: nil,
                alwaysEnabled: false,
                limit: nil,
                reachedLimit: nil,
                openProfile: nil,
                sendMessage: nil,
                initialSelectedPeers: peers
            ))
            controller.navigationPresentation = .modal
            if let navigationController = parentController.navigationController as? NavigationController {
                navigationController.pushViewController(controller)
            } else if let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController {
                navigationController.pushViewController(controller)
            }

            let _ = (controller.result
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak controller, weak parentController] result in
                guard let parentController else {
                    return
                }
                guard case let .result(rawPeerIds, _) = result else {
                    controller?.dismiss()
                    return
                }
                let peerIds = rawPeerIds.compactMap { id -> EnginePeer.Id? in
                    if case let .peer(id) = id {
                        return id
                    }
                    return nil
                }
                if peerIds.isEmpty {
                    controller?.dismiss()
                    return
                }

                let isVideo = controller?.isCallVideoOptionSelected ?? false

                if peerIds.count == 1 {
                    controller?.dismiss()
                    self.performCall(context: context, parentController: parentController, peerId: peerIds[0], isVideo: isVideo, began: {
                        let _ = (context.sharedContext.hasOngoingCall.get()
                        |> filter { $0 }
                        |> timeout(1.0, queue: Queue.mainQueue(), alternate: .single(true))
                        |> delay(0.5, queue: Queue.mainQueue())
                        |> take(1)
                        |> deliverOnMainQueue).startStandalone(next: { _ in
                            if let controller, let navigationController = controller.navigationController as? NavigationController {
                                if navigationController.viewControllers.last === controller {
                                    let _ = navigationController.popViewController(animated: true)
                                }
                            }
                        })
                    })
                } else {
                    self.createGroupCall(context: context, parentController: parentController, peerIds: peerIds, isVideo: isVideo, completion: {
                        controller?.dismiss()
                    })
                }
            })
        })
    }
    
    private func performCall(context: AccountContext, parentController: ViewController, peerId: EnginePeer.Id, isVideo: Bool, began: (() -> Void)? = nil) {
        let _ = (context.account.viewTracker.peerView(peerId)
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { [weak parentController] view in
            guard let parentController else {
                return
            }
            guard let peer = peerViewMainPeer(view) else {
                return
            }
                
            if let cachedUserData = view.cachedData as? CachedUserData, cachedUserData.callsPrivate {
                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                parentController.push(context.sharedContext.makeSendInviteLinkScreen(context: context, subject: .groupCall(.create), peers: [TelegramForbiddenInvitePeer(
                    peer: EnginePeer(peer),
                    canInviteWithPremium: false,
                    premiumRequiredToContact: false
                )], theme: presentationData.theme))
                return
            }
            
            context.requestCall(peerId: peerId, isVideo: isVideo, completion: {
                began?()
            })
        })
    }
    
    private func createGroupCall(context: AccountContext, parentController: ViewController, peerIds: [EnginePeer.Id], isVideo: Bool, completion: (() -> Void)? = nil) {
        parentController.view.endEditing(true)
        
        var cancelImpl: (() -> Void)?
        var signal = context.engine.calls.createConferenceCall()
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let progressSignal = Signal<Never, NoError> { [weak parentController] subscriber in
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                cancelImpl?()
            }))
            parentController?.present(controller, in: .window(.root), with: ViewControllerPresentationArguments(presentationAnimation: .modalSheet))
            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async() {
                    controller?.dismiss()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.3, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()
        
        signal = signal
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        
        let disposable = (signal
        |> deliverOnMainQueue).startStandalone(next: { [weak parentController] call in
            guard let parentController else {
                return
            }
            
            let openCall: () -> Void = {
                let _ = context.sharedContext.callManager?.joinConferenceCall(
                    accountContext: context,
                    initialCall: EngineGroupCallDescription(
                        id: call.callInfo.id,
                        accessHash: call.callInfo.accessHash,
                        title: call.callInfo.title,
                        scheduleTimestamp: nil,
                        subscribedToScheduled: false,
                        isStream: false
                    ),
                    reference: .id(id: call.callInfo.id, accessHash: call.callInfo.accessHash),
                    beginWithVideo: isVideo,
                    invitePeerIds: peerIds,
                    endCurrentIfAny: true,
                    unmuteByDefault: true
                )
                completion?()
            }
            
            if !peerIds.isEmpty {
                openCall()
            } else {
                let controller = InviteLinkInviteController(
                    context: context,
                    updatedPresentationData: nil,
                    mode: .groupCall(InviteLinkInviteController.Mode.GroupCall(callId: call.callInfo.id, accessHash: call.callInfo.accessHash, isRecentlyCreated: true, canRevoke: true)),
                    initialInvite: .link(link: call.link, title: nil, isPermanent: true, requestApproval: false, isRevoked: false, adminId: context.account.peerId, date: 0, startDate: nil, expireDate: nil, usageLimit: nil, count: nil, requestedCount: nil, pricing: nil),
                    parentNavigationController: parentController.navigationController as? NavigationController,
                    completed: { [weak parentController] result in
                        guard let parentController else {
                            return
                        }
                        if let result {
                            switch result {
                            case .linkCopied:
                                let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                                parentController.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "anim_linkcopied", scale: 0.08, colors: ["info1.info1.stroke": UIColor.clear, "info2.info2.Fill": UIColor.clear], title: nil, text: presentationData.strings.CallList_ToastCallLinkCopied_Text, customUndoText: presentationData.strings.CallList_ToastCallLinkCopied_Action, timeout: nil), elevatedLayout: false, animateInAsReplacement: false, action: { action in
                                    if case .undo = action {
                                        openCall()
                                    }
                                    return false
                                }), in: .window(.root))
                            case .openCall:
                                openCall()
                            }
                        }
                    }
                )
                parentController.present(controller, in: .window(.root), with: nil)
            }
        })
        
        cancelImpl = {
            disposable.dispose()
        }
    }
    
    public func openExternalUrl(context: AccountContext, urlContext: OpenURLContext, url: String, forceExternal: Bool, presentationData: PresentationData, navigationController: NavigationController?, dismissInput: @escaping () -> Void) {
        openExternalUrlImpl(context: context, urlContext: urlContext, url: url, forceExternal: forceExternal, presentationData: presentationData, navigationController: navigationController, dismissInput: dismissInput)
    }
    
    public func chatAvailableMessageActions(engine: TelegramEngine, accountPeerId: EnginePeer.Id, messageIds: Set<EngineMessage.Id>, keepUpdated: Bool) -> Signal<ChatAvailableMessageActions, NoError> {
        return chatAvailableMessageActionsImpl(engine: engine, accountPeerId: accountPeerId, messageIds: messageIds, keepUpdated: keepUpdated)
    }
    
    public func chatAvailableMessageActions(engine: TelegramEngine, accountPeerId: EnginePeer.Id, messageIds: Set<EngineMessage.Id>, messages: [EngineMessage.Id: EngineMessage] = [:], peers: [EnginePeer.Id: EnginePeer] = [:]) -> Signal<ChatAvailableMessageActions, NoError> {
        return chatAvailableMessageActionsImpl(engine: engine, accountPeerId: accountPeerId, messageIds: messageIds, messages: messages.mapValues({ $0._asMessage() }), peers: peers.mapValues({ $0._asPeer() }), keepUpdated: false)
    }
    
    public func navigateToChatController(_ params: NavigateToChatControllerParams) {
        navigateToChatControllerImpl(params)
    }
    
    public func navigateToForumChannel(context: AccountContext, peerId: EnginePeer.Id, navigationController: NavigationController) {
        navigateToForumChannelImpl(context: context, peerId: peerId, navigationController: navigationController)
    }
    
    public func navigateToForumThread(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64, messageId: EngineMessage.Id?, navigationController: NavigationController, activateInput: ChatControllerActivateInput?, scrollToEndIfExists: Bool, keepStack: NavigateToChatKeepStack, animated: Bool) -> Signal<Never, NoError> {
        return navigateToForumThreadImpl(context: context, peerId: peerId, threadId: threadId, messageId: messageId, navigationController: navigationController, activateInput: activateInput, scrollToEndIfExists: scrollToEndIfExists, keepStack: keepStack, animated: animated)
    }
    
    public func chatControllerForForumThread(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64) -> Signal<ChatController, NoError> {
        return chatControllerForForumThreadImpl(context: context, peerId: peerId, threadId: threadId)
    }
    
    public func openStorageUsage(context: AccountContext) {
        guard let navigationController = self.mainWindow?.viewController as? NavigationController else {
            return
        }
        let controller = StorageUsageScreen(context: context, makeStorageUsageExceptionsScreen: { category in
            return storageUsageExceptionsScreen(context: context, category: category)
        })
        navigationController.pushViewController(controller)
    }
    
    public func openLocationScreen(context: AccountContext, messageId: EngineMessage.Id, navigationController: NavigationController) {
        var found = false
        for controller in navigationController.viewControllers.reversed() {
            if let controller = controller as? LocationViewController, controller.subject.id.peerId == messageId.peerId {
                controller.goToUserLocation(visibleRadius: nil)
                found = true
                break
            }
        }
        
        if !found {
            let controllerParams = LocationViewParams(sendLiveLocation: { location in
                //let outMessage: EnqueueMessage = .message(text: "", attributes: [], mediaReference: .standalone(media: location), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil)
//                params.enqueueMessage(outMessage)
            }, stopLiveLocation: { messageId in
                if let messageId = messageId {
                    context.liveLocationManager?.cancelLiveLocation(peerId: messageId.peerId)
                }
            }, openUrl: { _ in }, openPeer: { peer in
//                params.openPeer(peer, .info)
            })
            
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
            |> deliverOnMainQueue).start(next: { message in
                guard let message = message else {
                    return
                }
                let controller = LocationViewController(context: context, subject: message, params: controllerParams)
                controller.navigationPresentation = .modal
                navigationController.pushViewController(controller)
            })
        }
    }
    
    public func resolveUrl(context: AccountContext, peerId: EnginePeer.Id?, url: String, skipUrlAuth: Bool) -> Signal<ResolvedUrl, NoError> {
        return resolveUrlImpl(context: context, peerId: peerId, url: url, skipUrlAuth: skipUrlAuth)
        |> mapToSignal { result -> Signal<ResolvedUrl, NoError> in
            switch result {
            case .progress:
                return .complete()
            case let .result(value):
                return .single(value)
            }
        }
    }
    
    public func resolveUrlWithProgress(context: AccountContext, peerId: EnginePeer.Id?, url: String, skipUrlAuth: Bool) -> Signal<ResolveUrlResult, NoError> {
        return resolveUrlImpl(context: context, peerId: peerId, url: url, skipUrlAuth: skipUrlAuth)
    }
    
    public func openResolvedUrl(_ resolvedUrl: ResolvedUrl, context: AccountContext, urlContext: OpenURLContext, navigationController: NavigationController?, forceExternal: Bool, forceUpdate: Bool, openPeer: @escaping (EnginePeer, ChatControllerInteractionNavigateToPeer) -> Void, sendFile: ((FileMediaReference) -> Void)?, sendSticker: ((FileMediaReference, UIView?, CGRect?) -> Bool)?, sendEmoji: ((String, ChatTextInputTextCustomEmojiAttribute) -> Void)?, requestMessageActionUrlAuth: ((MessageActionUrlSubject) -> Void)?, joinVoiceChat: ((EnginePeer.Id, String?, CachedChannelData.ActiveCall) -> Void)?, present: @escaping (ViewController, Any?) -> Void, dismissInput: @escaping () -> Void, contentContext: Any?, progress: Promise<Bool>?, completion: (() -> Void)?) {
        openResolvedUrlImpl(resolvedUrl, context: context, urlContext: urlContext, navigationController: navigationController, forceExternal: forceExternal, forceUpdate: forceUpdate, openPeer: openPeer, sendFile: sendFile, sendSticker: sendSticker, sendEmoji: sendEmoji, requestMessageActionUrlAuth: requestMessageActionUrlAuth, joinVoiceChat: joinVoiceChat, present: present, dismissInput: dismissInput, contentContext: contentContext, progress: progress, completion: completion)
    }

    public func openUserGeneratedUrl(context: AccountContext, peerId: EnginePeer.Id?, url: String, webpage: TelegramMediaWebpage?, concealed: Bool, forceConcealed: Bool, skipUrlAuth: Bool, skipConcealedAlert: Bool, forceDark: Bool, present: @escaping (ViewController) -> Void, openResolved: @escaping (ResolvedUrl) -> Void, progress: Promise<Bool>?, alertDisplayUpdated: ((ViewController?) -> Void)?, concealedAlertOption: OpenUserGeneratedUrlConcealedAlertOption?) -> Disposable {
        return OpenUserGeneratedUrl.openUserGeneratedUrl(context: context, peerId: peerId, url: url, webpage: webpage, concealed: concealed, forceConcealed: forceConcealed, skipUrlAuth: skipUrlAuth, skipConcealedAlert: skipConcealedAlert, forceDark: forceDark, present: present, openResolved: openResolved, progress: progress, alertDisplayUpdated: alertDisplayUpdated, concealedAlertOption: concealedAlertOption)
    }

    public func makeDeviceContactInfoController(context: ShareControllerAccountContext, environment: ShareControllerEnvironment, subject: DeviceContactInfoSubject, completed: (() -> Void)?, cancelled: (() -> Void)?) -> ViewController {
        return deviceContactInfoController(context: context, environment: environment, subject: subject, completed: completed, cancelled: cancelled)
    }

    public func makeChatController(context: AccountContext, chatLocation: ChatLocation, subject: ChatControllerSubject?, botStart: ChatControllerInitialBotStart?, mode: ChatControllerPresentationMode, params: ChatControllerParams?) -> ChatController {
        return ChatControllerImpl(context: context, chatLocation: chatLocation, subject: subject, botStart: botStart, mode: mode, params: params)
    }
    
    public func makeChatHistoryListNode(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>),
        chatLocation: ChatLocation,
        chatLocationContextHolder: Atomic<ChatLocationContextHolder?>,
        tag: EngineHistoryViewInputTag?,
        source: ChatHistoryListSource,
        subject: ChatControllerSubject?,
        controllerInteraction: ChatControllerInteractionProtocol,
        selectedMessages: Signal<Set<EngineMessage.Id>?, NoError>,
        mode: ChatHistoryListMode
    ) -> ChatHistoryListNode {
        return ChatHistoryListNodeImpl(
            context: context,
            updatedPresentationData: updatedPresentationData,
            systemStyle: .glass,
            chatLocation: chatLocation,
            chatLocationContextHolder: chatLocationContextHolder,
            adMessagesContext: nil,
            tag: tag,
            source: source,
            subject: subject,
            controllerInteraction: controllerInteraction as! ChatControllerInteraction,
            selectedMessages: selectedMessages,
            mode: mode,
            isChatPreview: false,
            messageTransitionNode: { return nil }
        )
    }
    
    public func subscribeChatListData(context: AccountContext, location: ChatListControllerLocation) -> Signal<EngineChatList, NoError> {
        return chatListViewForLocation(chatListLocation: location, location: .initial(count: 100, filter: nil), account: context.account, shouldLoadCanMessagePeer: false)
        |> map { update -> EngineChatList in
            return update.list
        }
    }
    
    public func makePeerSharedMediaController(context: AccountContext, peerId: EnginePeer.Id) -> ViewController? {
        return nil
    }
    
    public func makeChatRecentActionsController(context: AccountContext, peer: EnginePeer, adminPeerId: EnginePeer.Id?, starsState: StarsRevenueStats?) -> ViewController {
        return ChatRecentActionsController(context: context, peer: peer, adminPeerId: adminPeerId, starsState: starsState)
    }
    
    public func presentContactsWarningSuppression(context: AccountContext, present: (ViewController, Any?) -> Void) {
        presentContactsWarningSuppressionImpl(context: context, present: present)
    }
    
    public func makeContactSelectionController(_ params: ContactSelectionControllerParams) -> ContactSelectionController {
        return ContactSelectionControllerImpl(params)
    }
    
    public func makeContactMultiselectionController(_ params: ContactMultiselectionControllerParams) -> ContactMultiselectionController {
        return ContactMultiselectionControllerImpl(params)
    }
    
    public func makeComposeController(context: AccountContext) -> ViewController {
        return ComposeControllerImpl(context: context)
    }
    
    public func makeProxySettingsController(context: AccountContext) -> ViewController {
        return proxySettingsController(context: context)
    }
    
    public func makeLocalizationListController(context: AccountContext) -> ViewController {
        return LocalizationListController(context: context)
    }
    
    public func openAddContact(context: AccountContext, peer: EnginePeer?, firstName: String, lastName: String, phoneNumber: String, label: String, present: @escaping (ViewController, Any?) -> Void, pushController: @escaping (ViewController) -> Void, completed: @escaping () -> Void) {
        openAddContactImpl(context: context, peer: peer, firstName: firstName, lastName: lastName, phoneNumber: phoneNumber, label: label, present: present, pushController: pushController, completed: completed)
    }
    
    public func openAddPersonContact(context: AccountContext, peerId: EnginePeer.Id, pushController: @escaping (ViewController) -> Void, present: @escaping (ViewController, Any?) -> Void) {
        openAddPersonContactImpl(context: context, peerId: peerId, pushController: pushController, present: present)
    }
    
    public func makeCreateGroupController(context: AccountContext, peerIds: [EnginePeer.Id], initialTitle: String?, mode: CreateGroupMode, completion: ((EnginePeer.Id, @escaping () -> Void) -> Void)?) -> ViewController {
        return createGroupControllerImpl(context: context, peerIds: peerIds, initialTitle: initialTitle, mode: mode, completion: completion)
    }

    public func makeCreateChannelController(context: AccountContext, completion: @escaping (EnginePeer.Id, @escaping () -> Void) -> Void) -> ViewController {
        return createChannelController(context: context, mode: .community, completion: completion)
    }
    
    public func openRequestedPeerSelection(context: AccountContext, botId: EnginePeer.Id?, botName: String, peerType: ReplyMarkupButtonRequestPeerType, maxQuantity: Int32, push: @escaping (ViewController) -> Void, present: @escaping (ViewController) -> Void, completion: @escaping ([EnginePeer.Id]) -> Void) {
        openRequestedPeerSelectionImpl(context: context, presentationData: context.sharedContext.currentPresentationData.with { $0 }, botId: botId, botName: botName, peerType: peerType, maxQuantity: maxQuantity, push: push, present: present, completion: completion)
    }
    
    /// Decides chat list v2 (the default) for this process from the primary account's configuration at launch, the last
    /// killswitch value that account's server sent and the debug opt-out (`ChatListV2Switch`); later calls return the
    /// first decision.
    func latchChatListV2(appConfiguration: AppConfiguration, accountId: AccountRecordId) -> Bool {
        return self.chatListV2Latch.decide {
            let debugOptOut = self.immediateExperimentalUISettings.chatListLegacy
            let serverKillswitch = ChatListV2Switch.serverKillswitch(hasServerConfiguration: appConfiguration.data != nil, appConfigurationValue: { key in
                return appConfiguration.data?[key]
            })
            let rememberedKillswitch = ChatListV2SwitchMemory().remembered(accountId: accountId.int64)
            let result = ChatListV2Switch.opensV2(debugOptOut: debugOptOut, serverKillswitch: serverKillswitch, rememberedKillswitch: rememberedKillswitch)
            Logger.shared.log("ChatListV2", "opens v2: \(result) (debug opt-out \(debugOptOut), server \(String(describing: serverKillswitch)), remembered \(String(describing: rememberedKillswitch)))")
            return result
        }
    }
    
    /// Decides Settings v2 for this process as `latchChatListV2` decides the chat list (`SettingsV2Switch`); later calls
    /// return the first decision.
    func latchSettingsV2(appConfiguration: AppConfiguration, accountId: AccountRecordId) -> Bool {
        return self.settingsV2Latch.decide {
            var debugFlag = self.immediateExperimentalUISettings.settingsV2
            #if DEBUG
            // `SIMCTL_CHILD_TG_SETTINGS_V2=1 xcrun simctl launch …`: Settings v2 for this launch only, without the Debug
            // Settings row (a shared simulator keeps its owner's flags).
            if ProcessInfo.processInfo.environment["TG_SETTINGS_V2"] == "1" {
                debugFlag = true
            }
            #endif
            let serverKillswitch = SettingsV2Switch.serverKillswitch(hasServerConfiguration: appConfiguration.data != nil, appConfigurationValue: { key in
                return appConfiguration.data?[key]
            })
            let rememberedKillswitch = SettingsV2SwitchMemory().remembered(accountId: accountId.int64)
            let result = SettingsV2Switch.opensV2(debugFlag: debugFlag, serverKillswitch: serverKillswitch, rememberedKillswitch: rememberedKillswitch)
            Logger.shared.log("SettingsV2", "opens v2: \(result) (debug flag \(debugFlag), server \(String(describing: serverKillswitch)), remembered \(String(describing: rememberedKillswitch)))")
            return result
        }
    }

    public func makeChatListController(context: AccountContext, location: ChatListControllerLocation, controlsHistoryPreload: Bool, hideNetworkActivityStatus: Bool, previewing: Bool, enableDebugActions: Bool, isSideList: Bool) -> ChatListController {
        // The process's decision, never the passed context's configuration: a temporary context's is the default.
        if self.chatListV2Enabled == true {
            return ChatListV2Screen(context: context, location: location, controlsHistoryPreload: controlsHistoryPreload, hideNetworkActivityStatus: hideNetworkActivityStatus, previewing: previewing, enableDebugActions: enableDebugActions, isSideList: isSideList)
        }
        return ChatListControllerImpl(context: context, location: location, controlsHistoryPreload: controlsHistoryPreload, hideNetworkActivityStatus: hideNetworkActivityStatus, previewing: previewing, enableDebugActions: enableDebugActions, isSideList: isSideList)
    }
    
    public func makePeerSelectionController(_ params: PeerSelectionControllerParams) -> PeerSelectionController {
        return PeerSelectionControllerImpl(params)
    }
    
    public func openAddPeerMembers(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, parentController: ViewController, groupPeer: EnginePeer, selectAddMemberDisposable: MetaDisposable, addMemberDisposable: MetaDisposable) {
        return presentAddMembersImpl(context: context, updatedPresentationData: updatedPresentationData, parentController: parentController, groupPeer: groupPeer, selectAddMemberDisposable: selectAddMemberDisposable, addMemberDisposable: addMemberDisposable)
    }
    
    public func makeChatMessagePreviewItem(context: AccountContext, messages: [EngineMessage], theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder, forcedResourceStatus: FileMediaResourceStatus?, tapMessage: ((EngineMessage) -> Void)?, clickThroughMessage: ((UIView?, CGPoint?) -> Void)? = nil, backgroundNode: ASDisplayNode?, availableReactions: AvailableReactions?, accountPeer: EnginePeer?, isCentered: Bool, isPreview: Bool, isStandalone: Bool, rank: String?, rankRole: ChatRankInfoScreenRole?, isGiftMessageComposerPreview: Bool, activateGiftMessageInput: (() -> Void)?, requestUpdate: (() -> Void)?) -> ListViewItem {
        return self.makeStandaloneChatMessageItem(context: context, messages: messages, theme: theme, strings: strings, wallpaper: wallpaper, fontSize: fontSize, chatBubbleCorners: chatBubbleCorners, dateTimeFormat: dateTimeFormat, nameOrder: nameOrder, forcedResourceStatus: forcedResourceStatus, tapMessage: tapMessage, clickThroughMessage: clickThroughMessage, backgroundNode: backgroundNode, availableReactions: availableReactions, accountPeer: accountPeer, isCentered: isCentered, isPreview: isPreview, isStandalone: isStandalone, rank: rank, rankRole: rankRole, isGiftMessageComposerPreview: isGiftMessageComposerPreview, activateGiftMessageInput: activateGiftMessageInput, feedActions: nil, requestUpdate: requestUpdate)
    }

    public func makeChatMessageFeedItem(context: AccountContext, messages: [EngineMessage], presentationData: PresentationData, accountPeer: EnginePeer?, actions: ChatMessageFeedItemActions) -> ListViewItem {
        // Not a preview: a preview hides a link preview's action button (Instant View), and the feed shows it.
        // No tails: the text and link preview content nodes draw no status line (views, time) then, and the row
        // shows both in its channel line instead; the bubble's shape does not matter, it draws no background.
        let corners = presentationData.chatBubbleCorners
        let feedCorners = PresentationChatBubbleCorners(mainRadius: corners.mainRadius, auxiliaryRadius: corners.auxiliaryRadius, mergeBubbleCorners: corners.mergeBubbleCorners, hasTails: false, serifMessageText: corners.serifMessageText)
        let theme: PresentationTheme
        if let cached = self.chatMessageFeedItemTheme, cached.base === presentationData.theme {
            theme = cached.theme
        } else {
            theme = makeChatMessageFeedItemTheme(presentationData.theme)
            self.chatMessageFeedItemTheme = (presentationData.theme, theme)
        }
        return self.makeStandaloneChatMessageItem(context: context, messages: messages, theme: theme, strings: presentationData.strings, wallpaper: presentationData.chatWallpaper, fontSize: presentationData.chatFontSize, chatBubbleCorners: feedCorners, dateTimeFormat: presentationData.dateTimeFormat, nameOrder: presentationData.nameDisplayOrder, forcedResourceStatus: nil, tapMessage: nil, clickThroughMessage: nil, backgroundNode: nil, availableReactions: nil, accountPeer: accountPeer, isCentered: false, isPreview: false, isStandalone: true, rank: nil, rankRole: nil, isGiftMessageComposerPreview: false, activateGiftMessageInput: nil, feedActions: actions, requestUpdate: actions.requestUpdate)
    }

    /// The item behind both the preview and the feed bubble; `feedActions` is set for the feed, which draws no
    /// bubble background or author line and routes its taps to the host.
    private func makeStandaloneChatMessageItem(context: AccountContext, messages: [EngineMessage], theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder, forcedResourceStatus: FileMediaResourceStatus?, tapMessage: ((EngineMessage) -> Void)?, clickThroughMessage: ((UIView?, CGPoint?) -> Void)?, backgroundNode: ASDisplayNode?, availableReactions: AvailableReactions?, accountPeer: EnginePeer?, isCentered: Bool, isPreview: Bool, isStandalone: Bool, rank: String?, rankRole: ChatRankInfoScreenRole?, isGiftMessageComposerPreview: Bool, activateGiftMessageInput: (() -> Void)?, feedActions: ChatMessageFeedItemActions?, requestUpdate: (() -> Void)?) -> ListViewItem {
        let messages = messages.map { $0._asMessage() }
        let controllerInteraction: ChatControllerInteraction

        controllerInteraction = ChatControllerInteraction(
            openMessage: { message, _ in
                if let feedActions {
                    return feedActions.openMessage(EngineMessage(message))
                }
                guard isGiftMessageComposerPreview, let tapMessage else {
                    return false
                }
                tapMessage(EngineMessage(message))
                return true
            },
            openPeer: { peer, _, _, _ in
                feedActions?.openPeer(peer)
            },
            openPeerMention: { _, _ in },
            openMessageContextMenu: { _, _, _, _, _, _ in },
            openMessageReactionContextMenu: { _, _, _, _ in
            },
            updateMessageReaction: { _, _, _, _ in },
            activateMessagePinch: { _ in
            },
            openMessageContextActions: { _, _, _, _ in },
            navigateToMessage: { _, id, _ in
                feedActions?.navigateToMessage(id)
            },
            navigateToMessageStandalone: { _ in
            },
            navigateToThreadMessage: { _, _, _ in
            },
            // The feed passes no `tapMessage` and gets none: with a closure in place the bubble answers a tap on its
            // plain text with an empty action of its own (and reply headers stop navigating), and the host's tap
            // never fires.
            tapMessage: isGiftMessageComposerPreview || feedActions != nil ? nil : { message in
                tapMessage?(EngineMessage(message))
            },
            clickThroughMessage: { view, location in
                clickThroughMessage?(view, location)
            },
            toggleMessagesSelection: { _, _ in },
            sendCurrentMessage: { _, _ in },
            sendMessage: { _, _ in },
            sendSticker: { _, _, _, _, _, _, _, _, _ in return false },
            sendEmoji: { _, _, _ in },
            sendGif: { _, _, _, _, _ in return false },
            sendBotContextResultAsGif: { _, _, _, _, _, _ in
                return false
            },
            editGif: { _, _ in
            },
            requestMessageActionCallback: { _, _, _, _, _ in },
            requestMessageActionUrlAuth: { _, _ in },
            activateSwitchInline: { _, _, _ in },
            openUrl: { url in
                feedActions?.openUrl(url.url)
            },
            openExternalInstantPage: { _ in
            },
            shareCurrentLocation: { _ in },
            shareAccountContact: { _ in },
            sendBotCommand: { _, _ in },
            openInstantPage: { message, _ in
                feedActions?.openInstantPage(EngineMessage(message))
            },
            openWallpaper: { _ in  },
            openTheme: { _ in  },
            openHashtag: { _, _ in },
            updateInputState: { _ in },
            updateInputMode: { f in
                if case .text = f(.none) {
                    activateGiftMessageInput?()
                }
            },
            updatePresentationState: { _ in },
            openMessageShareMenu: { _ in
            },
            presentController: { _, _ in
            },
            presentControllerInCurrent: { _, _ in
            },
            navigationController: {
                return nil
            },
            chatControllerNode: {
                return feedActions?.textSelection?.rootNode()
            },
            presentGlobalOverlayController: { controller, arguments in
                feedActions?.textSelection?.presentInGlobalOverlay(controller, arguments)
            },
            callPeer: { _, _ in },
            openConferenceCall: { _ in                
            },
            longTap: { action, params in
                if let feedActions {
                    openChatMessageFeedLongTap(context: context, actions: feedActions, action: action, params: params)
                }
            },
            todoItemLongTap: { _, _ in
            },
            pollOptionLongTap: { _, _ in
            },
            openCheckoutOrReceipt: { _, _ in
            },
            openSearch: {
            },
            setupReply: { _ in
            },
            canSetupReply: { _ in
                return .none
            },
            canSendMessages: {
                return false
            },
            navigateToFirstDateMessage: { _, _ in
            },
            requestRedeliveryOfFailedMessages: { _ in
            },
            addContact: { _ in
            },
            rateCall: { _, _, _ in
            },
            requestSelectMessagePollOptions: { _, _ in
            },
            requestAddMessagePollOption: { _, _, _, _, _ in
            },
            requestOpenMessagePollResults: { _, _ in
            },
            openAppStorePage: {
            },
            displayMessageTooltip: { _, _, _, _, _ in
            },
            seekToTimecode: { _, _, _ in
            },
            scheduleCurrentMessage: { _ in
            },
            sendScheduledMessagesNow: { _ in
            },
            editScheduledMessagesTime: { _ in
            },
            performTextSelectionAction: { _, canCopy, text, entities, action in
                guard let textSelection = feedActions?.textSelection else {
                    return
                }
                switch action {
                case .copy:
                    textSelection.perform(.copy(text))
                case .share:
                    textSelection.perform(.share(text.string))
                case .lookup:
                    textSelection.perform(.lookUp(text.string))
                case .speak:
                    textSelection.perform(.speak(text.string))
                case .translate:
                    textSelection.perform(.translate(text.string, entities ?? [], canCopy: canCopy))
                case .quote:
                    // A feed bubble's selection offers no Quote: it replies in a chat.
                    break
                }
            },
            displayImportedMessageTooltip: { _ in
            },
            displaySwipeToReplyHint: {
            },
            dismissReplyMarkupMessage: { _ in
            },
            openMessagePollResults: { _, _ in
            },
            openPollCreation: { _, _ in
            },
            openPollMedia: { _, _ in
            },
            displayPollSolution: { _, _ in
            },
            displayPsa: { _, _ in
            },
            displayDiceTooltip: { _ in
            },
            animateDiceSuccess: { _, _ in
            },
            displayPremiumStickerTooltip: { _, _ in
            },
            displayEmojiPackTooltip: { _, _ in
            },
            openPeerContextMenu: { _, _, _, _, _ in
            },
            openMessageReplies: { _, _, _ in
            },
            openReplyThreadOriginalMessage: { _ in
            },
            openMessageStats: { _ in
            },
            editMessageMedia: { _, _ in
            },
            copyText: { _ in
            },
            displayUndo: { _ in
            },
            isAnimatingMessage: { _ in
                return false
            },
            getMessageTransitionNode: {
                return nil
            },
            updateChoosingSticker: { _ in
            },
            commitEmojiInteraction: { _, _, _, _ in
            },
            openLargeEmojiInfo: { _, _, _ in
            },
            openJoinLink: { _ in
            },
            openWebView: { _, _, _, _, _ in
            },
            activateAdAction: { _, _, _, _ in
            },
            adContextAction: { _, _, _ in
            },
            removeAd: { _ in
            },
            openRequestedPeerSelection: { _, _, _, _ in
            },
            saveMediaToFiles: { _ in
            },
            openNoAdsDemo: {
            },
            openAdsInfo: {
            },
            displayGiveawayParticipationStatus: { _ in
            },
            openPremiumStatusInfo: { _, _, _, _ in
            },
            openRecommendedChannelContextMenu: { _, _, _ in
            },
            openGroupBoostInfo: { _, _ in
            },
            openStickerEditor: {
            },
            openAgeRestrictedMessageMedia: { _, _ in
            },
            playMessageEffect: { _ in
            },
            editMessageFactCheck: { _ in
            },
            sendGift: { _ in
            },
            openUniqueGift: { _ in
            },
            openMessageFeeException: {
            },
            // A preview's content that changed its size (a widget reporting its height) asks its host to lay it out again.
            requestMessageUpdate: { _, _, _ in
                requestUpdate?()
            },
            cancelInteractiveKeyboardGestures: {
            },
            dismissTextInput: {
            },
            scrollToMessageId: { _, _ in
            },
            scrollToMessageIdWithAnchor: { _, _ in
            },
            navigateToStory: { _, _ in
            },
            attemptedNavigationToPrivateQuote: { _ in
            },
            forceUpdateWarpContents: {
            },
            playShakeAnimation: {
            },
            displayQuickShare: { _, _ ,_ in
            },
            updateChatLocationThread: { _, _ in
            },
            requestToggleTodoMessageItem: { _, _, _ in
            },
            displayTodoToggleUnavailable: { _ in
            },
            openStarsPurchase: { _ in
            },
            openRankInfo: { _, _, _ in
            },
            openSetPeerAvatar: {
            },
            displayPollRestrictedToast: { _ in
            },
            // The feed's videos play as the chat's do, by the user's autoplay settings.
            automaticMediaDownloadSettings: feedActions != nil ? self.currentAutomaticMediaDownloadSettings : MediaAutoDownloadSettings.defaultSettings,
            pollActionState: ChatInterfacePollActionState(),
            stickerSettings: ChatInterfaceStickerSettings(),
            presentationContext: ChatPresentationContext(context: context, backgroundNode: backgroundNode as? WallpaperBackgroundNode)
        )
        // A feed search's result: its query highlighted in the text, as a chat's in-message search highlights it (the
        // bubble reads it as it lays out).
        if let searchTextHighlight = feedActions?.searchTextHighlight, !searchTextHighlight.isEmpty {
            controllerInteraction.searchTextHighightState = (searchTextHighlight, messages.map(\.index))
        }
        
        var entryAttributes = ChatMessageEntryAttributes()
        entryAttributes.isCentered = isCentered
        entryAttributes.isGiftMessageComposerPreview = isGiftMessageComposerPreview
        if let rank {
            switch rankRole {
            case .creator:
                entryAttributes.rank = .creator(rank)
            case .admin:
                entryAttributes.rank = .admin(rank)
            default:
                entryAttributes.rank = .member(rank)
            }
        }
        
        let content: ChatMessageItemContent
        let chatLocation: ChatLocation
        if messages.count > 1 {
            content = .group(messages: messages.map { ($0, true, .none, entryAttributes, nil) })
            chatLocation = .peer(id: messages.first!.id.peerId)
        } else {
            content = .message(message: messages.first!, read: true, selection: .none, attributes: entryAttributes, location: nil)
            chatLocation = .peer(id: messages.first!.id.peerId)
        }
        
        return ChatMessageItemImpl(
            presentationData: ChatPresentationData(
                theme: ChatPresentationThemeData(theme: theme, wallpaper: wallpaper),
                fontSize: fontSize,
                strings: strings,
                dateTimeFormat: dateTimeFormat,
                nameDisplayOrder: nameOrder,
                disableAnimations: false,
                largeEmoji: false,
                chatBubbleCorners: chatBubbleCorners,
                animatedEmojiScale: 1.0,
                isPreview: isPreview
            ),
            context: context,
            chatLocation: chatLocation,
            associatedData: ChatMessageItemAssociatedData(
                automaticDownloadPeerType: .contact,
                automaticDownloadPeerId: nil,
                automaticDownloadNetworkType: .cellular,
                isRecentActions: false,
                subject: nil,
                contactsPeerIds: Set(),
                animatedEmojiStickers: [:],
                premiumGiftStickers: context.premiumGiftStickersValue,
                tonGiftStickers: context.tonGiftStickersValue,
                forcedResourceStatus: forcedResourceStatus,
                availableReactions: availableReactions,
                availableMessageEffects: nil,
                savedMessageTags: nil,
                defaultReaction: nil,
                areStarReactionsEnabled: false,
                isPremium: false,
                accountPeer: accountPeer,
                forceInlineReactions: true,
                // A feed post whose translation is on its way: its text shimmers until the translation is stored, as a
                // translated chat's messages do.
                translateToLanguage: feedActions?.translateToLanguage,
                isStandalone: isStandalone,
                showTextAsPlaceholder: rank != nil,
                hidesBubbleBackground: feedActions != nil,
                hidesAuthorHeader: feedActions != nil,
                hidesShareButton: feedActions != nil,
                // 17 pt on 22 pt lines: the line (20.29 at 17 pt) and 8.45 % of it.
                textLineSpacing: feedActions != nil ? 0.0845 : nil,
                hostHandlesGestures: feedActions != nil,
                grayscaleTranslatingShimmer: feedActions != nil
            ),
            controllerInteraction: controllerInteraction,
            content: content,
            disableDate: true,
            additionalContent: nil
        )
    }
    
    public func makeChatMessageDateHeaderItem(context: AccountContext, timestamp: Int32, theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder) -> ListViewItemHeader {
        return ChatMessageDateHeader(timestamp: timestamp, separableThreadId: nil, scheduled: false, displayHeader: nil, presentationData: ChatPresentationData(theme: ChatPresentationThemeData(theme: theme, wallpaper: wallpaper), fontSize: fontSize, strings: strings, dateTimeFormat: dateTimeFormat, nameDisplayOrder: nameOrder, disableAnimations: false, largeEmoji: false, chatBubbleCorners: chatBubbleCorners, animatedEmojiScale: 1.0, isPreview: true), controllerInteraction: nil, context: context)
    }
    
    public func makeChatMessageAvatarHeaderItem(context: AccountContext, timestamp: Int32, peer: EnginePeer, message: EngineMessage, theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder) -> ListViewItemHeader {
        return ChatMessageAvatarHeader(timestamp: timestamp, peerId: peer.id, peer: peer, messageReference: nil, message: message, presentationData: ChatPresentationData(theme: ChatPresentationThemeData(theme: theme, wallpaper: wallpaper), fontSize: fontSize, strings: strings, dateTimeFormat: dateTimeFormat, nameDisplayOrder: nameOrder, disableAnimations: false, largeEmoji: false, chatBubbleCorners: chatBubbleCorners, animatedEmojiScale: 1.0, isPreview: true), context: context, controllerInteraction: nil, storyStats: nil)
    }
    
    public func displaySetPhoto(
        parentController: ViewController,
        context: AccountContext,
        peer: EnginePeer,
        completion: @escaping (UIImage?) -> Void,
        completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?
    ) {
        self.displaySetPhoto(
            parentController: parentController,
            context: context,
            peer: peer,
            canDelete: !peer.profileImageRepresentations.isEmpty,
            performDelete: {},
            completion: completion,
            completedWithUploadingImage: completedWithUploadingImage
        )
    }

    public func displaySetPhoto(
        parentController: ViewController,
        context: AccountContext,
        peer: EnginePeer,
        canDelete: Bool,
        performDelete: @escaping () -> Void,
        completion: @escaping (UIImage?) -> Void,
        completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?
    ) {
        self.displaySetPhoto(
            parentController: parentController,
            context: context,
            peer: peer,
            canDelete: canDelete,
            performDelete: performDelete,
            options: SetPhotoOptions(forceDark: false, allowsEmojiAvatar: true),
            completion: completion,
            completedWithUploadingImage: completedWithUploadingImage
        )
    }
    
    public func displaySetPhoto(
        parentController: ViewController,
        context: AccountContext,
        peer: EnginePeer,
        canDelete: Bool,
        performDelete: @escaping () -> Void,
        options: SetPhotoOptions,
        completion: @escaping (UIImage?) -> Void,
        completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?
    ) {
        PeerInfoScreenImpl.displaySetPhoto(
            parentController: parentController,
            context: context,
            peer: peer,
            canDelete: canDelete,
            performDelete: performDelete,
            options: options,
            completion: completion,
            completedWithUploadingImage: completedWithUploadingImage
        )
    }
    
    public func makeSuggestedAvatarEditor(context: AccountContext, message: EngineMessage, image: TelegramMediaImage, senderName: String, sourceView: UIView?, completion: @escaping (Any, @escaping () -> Void) -> Void) -> ViewController? {
        guard largestImageRepresentation(image.representations) != nil else {
            return nil
        }
        let mediaReference: AnyMediaReference = .message(message: MessageReference(message._asMessage()), media: image)
        let videoRepresentation = image.videoRepresentations.last
        let subjectKind = suggestedAvatarSubject(hasVideoRepresentation: videoRepresentation != nil)
        
        let imageSignal: Signal<(UIImage?, Bool), NoError> = fetchMediaData(context: context, userLocation: .other, mediaReference: mediaReference, forceVideo: false)
        |> map { value, _ -> (UIImage?, Bool) in
            if case let .data(data) = value, data.isComplete {
                return (UIImage(contentsOfFile: data.path), true)
            } else {
                return (nil, false)
            }
        }
        
        let videoSignal: Signal<(String?, Bool), NoError>
        if case .video = subjectKind {
            videoSignal = fetchMediaData(context: context, userLocation: .other, mediaReference: mediaReference, forceVideo: true)
            |> map { value, isImage -> (String?, Bool) in
                if case let .data(data) = value, data.isComplete, !isImage {
                    return (data.path, true)
                } else {
                    return (nil, false)
                }
            }
        } else {
            videoSignal = .single((nil, true))
        }
        
        let temporaryVideoPath = Atomic<String?>(value: nil)
        let subjectThumbnail = Atomic<UIImage?>(value: nil)
        let removeTemporaryVideo: () -> Void = {
            if let path = temporaryVideoPath.swap(nil) {
                let _ = try? FileManager.default.removeItem(atPath: path)
            }
        }
        
        let fetchedSubject: Signal<MediaEditorScreenImpl.Subject?, NoError> = combineLatest(imageSignal, videoSignal)
        |> filter { image, video in
            return image.1 && video.1
        }
        |> take(1)
        |> map { image, video -> MediaEditorScreenImpl.Subject? in
            if let videoPath = video.0, let videoRepresentation {
                var mp4Path = videoPath
                if !videoPath.lowercased().hasSuffix(".mp4") {
                    let tempPath = NSTemporaryDirectory() + "\(Int64.random(in: Int64.min ... Int64.max)).mp4"
                    let _ = try? FileManager.default.removeItem(atPath: tempPath)
                    let _ = try? FileManager.default.copyItem(atPath: videoPath, toPath: tempPath)
                    let _ = temporaryVideoPath.swap(tempPath)
                    mp4Path = tempPath
                }
                let _ = subjectThumbnail.swap(image.0)
                let duration = AVURLAsset(url: URL(fileURLWithPath: mp4Path)).duration.seconds
                return .video(videoPath: mp4Path, thumbnail: image.0, mirror: false, additionalVideoPath: nil, additionalThumbnail: nil, dimensions: videoRepresentation.dimensions, duration: duration, videoPositionChanges: [], additionalVideoPosition: .topLeft, fromCamera: false)
            } else if let image = image.0 {
                return .image(image: image, dimensions: PixelDimensions(image.size), additionalImage: nil, additionalImagePosition: .topLeft, fromCamera: false)
            } else {
                return nil
            }
        }
        |> deliverOnMainQueue
        
        let subjectPromise = Promise<MediaEditorScreenImpl.Subject?>()
        
        var transitionIn: MediaEditorScreenImpl.TransitionIn?
        if let sourceView {
            transitionIn = .gallery(MediaEditorScreenImpl.TransitionIn.GalleryTransitionIn(sourceView: sourceView, sourceRect: sourceView.bounds, sourceImage: nil))
        }
        let controller = MediaEditorScreenImpl(
            context: context,
            mode: .avatarEditor(clipStyle: .round),
            subject: subjectPromise.get(),
            transitionIn: transitionIn,
            transitionOut: { [weak sourceView] finished, _ in
                if !finished, let sourceView {
                    return MediaEditorScreenImpl.TransitionOut(destinationView: sourceView, destinationRect: sourceView.bounds, destinationCornerRadius: 0.0)
                }
                return nil
            },
            completion: { results, commit in
                guard var media = results.first?.media else {
                    return
                }
                if case let .video(video, coverImage, values, duration, dimensions) = media {
                    media = .video(video: video, coverImage: suggestedAvatarVideoCover(coverImage: coverImage, thumbnail: subjectThumbnail.with { $0 }), values: values, duration: duration, dimensions: dimensions)
                }
                completion(media, removeTemporaryVideo)
                commit({})
            } as ([MediaEditorScreenImpl.Result], @escaping (@escaping () -> Void) -> Void) -> Void
        )
        controller.avatarSuggestion = (senderName: senderName, isVideo: subjectKind == .video)
        let fetchDisposable = MetaDisposable()
        controller.cancelled = { _ in
            fetchDisposable.dispose()
            removeTemporaryVideo()
        }
        fetchDisposable.set(fetchedSubject.start(next: { [weak controller] subject in
            if let subject {
                subjectPromise.set(.single(subject))
            } else {
                Queue.mainQueue().justDispatch {
                    controller?.requestCancel()
                }
            }
        }))
        return controller
    }
    
    public func makeInstantPageController(context: AccountContext, message: EngineMessage, sourcePeerType: MediaAutoDownloadPeerType?) -> ViewController? {
        return makeInstantPageControllerImpl(context: context, message: message, sourcePeerType: sourcePeerType)
    }
    
    public func makeInstantPageController(context: AccountContext, webPage: TelegramMediaWebpage, anchor: String?, sourceLocation: InstantPageSourceLocation) -> ViewController {
        return makeInstantPageControllerImpl(context: context, webPage: webPage, anchor: anchor, sourceLocation: sourceLocation)
    }
    
    public func openChatWallpaper(context: AccountContext, message: EngineMessage, present: @escaping (ViewController, Any?) -> Void) {
        openChatWallpaperImpl(context: context, message: message, present: present)
    }
    
    public func makeRecentSessionsController(context: AccountContext, activeSessionsContext: ActiveSessionsContext) -> ViewController & RecentSessionsController {
        return recentSessionsController(context: context, activeSessionsContext: activeSessionsContext, webSessionsContext: context.engine.privacy.webSessions(), websitesOnly: false)
    }
    
    public func makeSimVerificationScreen(context: AccountContext, startsMainAction: Bool) -> ViewController {
        return SimVerificationScreen(context: context, startsMainAction: startsMainAction)
    }
    
    public func makeChatQrCodeScreen(context: AccountContext, peer: EnginePeer, threadId: Int64?, temporary: Bool) -> ViewController {
        return QrStudioScreen(context: context, peer: peer, threadId: threadId, temporary: temporary)
    }
    
    public func makePrivacyAndSecurityController(context: AccountContext) -> ViewController {
        return SettingsUI.makePrivacyAndSecurityController(context: context)
    }

    public func makeBioPrivacyController(context: AccountContext, settings: Promise<AccountPrivacySettings?>, present: @escaping (ViewController) -> Void) {
        SettingsUI.makeBioPrivacyController(context: context, settings: settings, present: present)
    }
    
    public func makeBirthdayPrivacyController(context: AccountContext, settings: Promise<AccountPrivacySettings?>, openedFromBirthdayScreen: Bool, present: @escaping (ViewController) -> Void) {
        SettingsUI.makeBirthdayPrivacyController(context: context, settings: settings, openedFromBirthdayScreen: openedFromBirthdayScreen, present: present)
    }
    
    public func makeSetupTwoFactorAuthController(context: AccountContext) -> ViewController {
        return SettingsUI.makeSetupTwoFactorAuthController(context: context)
    }
    
    public func makeStorageManagementController(context: AccountContext) -> ViewController {
        return StorageUsageScreen(context: context, makeStorageUsageExceptionsScreen: { [weak context] category in
            guard let context else {
                return nil
            }
            return storageUsageExceptionsScreen(context: context, category: category)
        })
    }
    
    public func makeAttachmentFileController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, audio: Bool, bannedSendMedia: (Int32, Bool)?, presentGallery: @escaping () -> Void, presentFiles: @escaping () -> Void, presentDocumentScanner: (() -> Void)?, send: @escaping ([AnyMediaReference], Bool, Int32?, NSAttributedString?) -> Void) -> AttachmentFileController {
        return makeAttachmentFileControllerImpl(context: context, updatedPresentationData: updatedPresentationData, mode: audio ? .audio(.chat) : .recent, bannedSendMedia: bannedSendMedia, presentGallery: presentGallery, presentFiles: presentFiles, presentDocumentScanner: presentDocumentScanner, send: send)
    }
    
    public func makeGalleryCaptionPanelView(context: AccountContext, chatLocation: ChatLocation, isScheduledMessages: Bool, isFile: Bool, hasTimer: Bool, customEmojiAvailable: Bool, present: @escaping (ViewController) -> Void, presentInGlobalOverlay: @escaping (ViewController) -> Void, getNavigationController: @escaping () -> NavigationController?) -> NSObject? {
        let inputPanelNode = LegacyMessageInputPanelNode(
            context: context,
            chatLocation: chatLocation,
            isScheduledMessages: isScheduledMessages,
            isFile: isFile,
            hasTimer: hasTimer,
            customEmojiAvailable: customEmojiAvailable,
            present: present,
            presentInGlobalOverlay: presentInGlobalOverlay,
            getNavigationController: getNavigationController
        )
        return inputPanelNode
    }
    
    public func makeHashtagSearchController(context: AccountContext, peer: EnginePeer?, query: String, stories: Bool, forceDark: Bool) -> ViewController {
        return HashtagSearchController(context: context, peer: peer, query: query, mode: stories ? .chatOnly : .generic, stories: stories, forceDark: forceDark)
    }
    
    public func makeStorySearchController(context: AccountContext, scope: StorySearchControllerScope, listContext: SearchStoryListContext?) -> ViewController {
        return StorySearchGridScreen(context: context, scope: scope, listContext: listContext)
    }
    
    public func makeMyStoriesController(context: AccountContext, isArchive: Bool) -> ViewController {
        return PeerInfoStoryGridScreen(context: context, peerId: context.account.peerId, scope: isArchive ? .archive : .saved)
    }
    
    public func makeStorySelectionController(context: AccountContext, peerId: EnginePeer.Id, excludeIds: [Int32], completion: @escaping ([EngineStoryItem]) -> Void) -> ViewController {
        return PeerInfoStoryGridScreen(context: context, peerId: peerId, scope: .saved, excludeIds: excludeIds, selectionModeCompletion: completion)
    }
    
    public func makeArchiveSettingsController(context: AccountContext) -> ViewController {
        return archiveSettingsController(context: context)
    }
    
    public func makeFilterSettingsController(context: AccountContext, modal: Bool, scrollToTags: Bool, dismissed: (() -> Void)?) -> ViewController {
        return chatListFilterPresetListController(context: context, mode: modal ? .modal : .default, scrollToTags: scrollToTags, dismissed: dismissed)
    }
    
    public func makeBusinessSetupScreen(context: AccountContext) -> ViewController {
        return PremiumIntroScreen(context: context, mode: .business, source: .settings, modal: false, forceDark: false)
    }
    
    public func makeChatbotSetupScreen(context: AccountContext, initialData: ChatbotSetupScreenInitialData) -> ViewController {
        return ChatbotSetupScreen(context: context, initialData: initialData as! ChatbotSetupScreen.InitialData)
    }
    
    public func makeChatbotSetupScreenInitialData(context: AccountContext) -> Signal<ChatbotSetupScreenInitialData, NoError> {
        return ChatbotSetupScreen.initialData(context: context)
    }
    
    public func makeBusinessLocationSetupScreen(context: AccountContext, initialValue: TelegramBusinessLocation?, completion: @escaping (TelegramBusinessLocation?) -> Void) -> ViewController {
        return BusinessLocationSetupScreen(context: context, initialValue: initialValue, completion: completion)
    }
    
    public func makeBusinessHoursSetupScreen(context: AccountContext, initialValue: TelegramBusinessHours?, completion: @escaping (TelegramBusinessHours?) -> Void) -> ViewController {
        return BusinessHoursSetupScreen(context: context, initialValue: initialValue, completion: completion)
    }
    
    public func makeAutomaticBusinessMessageSetupScreen(context: AccountContext, initialData: AutomaticBusinessMessageSetupScreenInitialData, isAwayMode: Bool) -> ViewController {
        return AutomaticBusinessMessageSetupScreen(context: context, initialData: initialData as! AutomaticBusinessMessageSetupScreen.InitialData, mode: isAwayMode ? .away : .greeting)
    }
    
    public func makeAutomaticBusinessMessageSetupScreenInitialData(context: AccountContext) -> Signal<AutomaticBusinessMessageSetupScreenInitialData, NoError> {
        return AutomaticBusinessMessageSetupScreen.initialData(context: context)
    }
    
    public func makeQuickReplySetupScreen(context: AccountContext, initialData: QuickReplySetupScreenInitialData) -> ViewController {
        return QuickReplySetupScreen(context: context, initialData: initialData as! QuickReplySetupScreen.InitialData, mode: .manage)
    }
    
    public func makeQuickReplySetupScreenInitialData(context: AccountContext) -> Signal<QuickReplySetupScreenInitialData, NoError> {
        return QuickReplySetupScreen.initialData(context: context)
    }
    
    public func makeBusinessIntroSetupScreen(context: AccountContext, initialData: BusinessIntroSetupScreenInitialData) -> ViewController {
        return BusinessIntroSetupScreen(context: context, initialData: initialData as! BusinessIntroSetupScreen.InitialData)
    }
    
    public func makeBusinessIntroSetupScreenInitialData(context: AccountContext) -> Signal<BusinessIntroSetupScreenInitialData, NoError> {
        return BusinessIntroSetupScreen.initialData(context: context)
    }
    
    public func makeBusinessLinksSetupScreen(context: AccountContext, initialData: BusinessLinksSetupScreenInitialData) -> ViewController {
        return BusinessLinksSetupScreen(context: context, initialData: initialData as! BusinessLinksSetupScreen.InitialData)
    }
    
    public func makeBusinessLinksSetupScreenInitialData(context: AccountContext) -> Signal<BusinessLinksSetupScreenInitialData, NoError> {
        return BusinessLinksSetupScreen.makeInitialData(context: context)
    }
    
    public func makeCollectibleItemInfoScreen(context: AccountContext, initialData: CollectibleItemInfoScreenInitialData) -> ViewController {
        // A username opens as its wallet sheet shows it, without the wallet's actions.
        if case let .username(username) = (initialData as! CollectibleItemInfoScreen.InitialData).collectibleItemInfo.subject {
            WalletUsernameBackdrops.shared.set(context: context, info: initialData.collectibleItemInfo, username: username)
            return WalletCollectibleScreen(context: context, username: username)
        }
        return CollectibleItemInfoScreen(context: context, initialData: initialData as! CollectibleItemInfoScreen.InitialData)
    }
    
    public func makeCollectibleItemInfoScreenInitialData(context: AccountContext, peerId: EnginePeer.Id, subject: CollectibleItemInfoScreenSubject) -> Signal<CollectibleItemInfoScreenInitialData?, NoError> {
        return CollectibleItemInfoScreen.initialData(context: context, peerId: peerId, subject: subject)
    }
    
    public func makeBotSettingsScreen(context: AccountContext, peerId: EnginePeer.Id?) -> ViewController {
        if let peerId {
            return botSettingsScreen(context: context, peerId: peerId)
        } else {
            return botListSettingsScreen(context: context)
        }
    }
    
    public func makeEditForumTopicScreen(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64, threadInfo: EngineMessageHistoryThread.Info, isHidden: Bool) -> ViewController {
        let controller = ForumCreateTopicScreen(context: context, peerId: peerId, mode: .edit(threadId: threadId, threadInfo: threadInfo, isHidden: isHidden))
        controller.navigationPresentation = .modal
        controller.completion = { [weak controller] title, fileId, _, isHidden in
            let _ = (context.engine.peers.editForumChannelTopic(id: peerId, threadId: threadId, title: title, iconFileId: fileId)
            |> deliverOnMainQueue).startStandalone(completed: {
                controller?.dismiss()
            })
            
            if let isHidden {
                let _ = (context.engine.peers.setForumChannelTopicHidden(id: peerId, threadId: threadId, isHidden: isHidden)
                |> deliverOnMainQueue).startStandalone(completed: {
                    controller?.dismiss()
                })
            }
        }
        return controller
    }
    
    private func mapIntroSource(source: PremiumIntroSource) -> PremiumSource {
        let mappedSource: PremiumSource
        switch source {
        case .settings:
            mappedSource = .settings
        case .stickers:
            mappedSource = .stickers
        case .reactions:
            mappedSource = .reactions
        case .ads:
            mappedSource = .ads
        case .upload:
            mappedSource = .upload
        case .groupsAndChannels:
            mappedSource = .groupsAndChannels
        case .pinnedChats:
            mappedSource = .pinnedChats
        case .publicLinks:
            mappedSource = .publicLinks
        case .savedGifs:
            mappedSource = .savedGifs
        case .savedStickers:
            mappedSource = .savedStickers
        case .folders:
            mappedSource = .folders
        case .chatsPerFolder:
            mappedSource = .chatsPerFolder
        case .appIcons:
            mappedSource = .appIcons
        case .accounts:
            mappedSource = .accounts
        case .about:
            mappedSource = .about
        case let .deeplink(reference):
            mappedSource = .deeplink(reference)
        case let .profile(peerId):
            mappedSource = .profile(peerId)
        case let .emojiStatus(peerId, fileId, file, packTitle):
            mappedSource = .emojiStatus(peerId, fileId, file, packTitle)
        case .voiceToText:
            mappedSource = .voiceToText
        case .fasterDownload:
            mappedSource = .fasterDownload
        case .translation:
            mappedSource = .translation
        case .stories:
            mappedSource = .stories
        case .storiesDownload:
            mappedSource = .storiesDownload
        case .storiesStealthMode:
            mappedSource = .storiesStealthMode
        case .storiesPermanentViews:
            mappedSource = .storiesPermanentViews
        case .storiesFormatting:
            mappedSource = .storiesFormatting
        case .storiesExpirationDurations:
            mappedSource = .storiesExpirationDurations
        case .storiesSuggestedReactions:
            mappedSource = .storiesSuggestedReactions
        case .storiesHigherQuality:
            mappedSource = .storiesHigherQuality
        case .storiesLinks:
            mappedSource = .storiesLinks
        case let .channelBoost(peerId):
            mappedSource = .channelBoost(peerId)
        case .nameColor:
            mappedSource = .nameColor
        case .similarChannels:
            mappedSource = .similarChannels
        case .wallpapers:
            mappedSource = .wallpapers
        case .presence:
            mappedSource = .presence
        case .readTime:
            mappedSource = .readTime
        case .messageTags:
            mappedSource = .messageTags
        case .folderTags:
            mappedSource = .folderTags
        case .messageEffects:
            mappedSource = .messageEffects
        case .animatedEmoji:
            mappedSource = .animatedEmoji
        case .todo:
            mappedSource = .todo
        case .copyProtection:
            mappedSource = .copyProtection
        case .aiTools:
            mappedSource = .aiTools
        case .richText:
            mappedSource = .richText
        case .videoMessages:
            mappedSource = .videoMessages
        case let .auth(price, days):
            mappedSource = .auth(price, days)
        case let .premiumGift(file):
            mappedSource = .premiumGift(file)
        }
        return mappedSource
    }
    
    public func makePremiumIntroController(context: AccountContext, source: PremiumIntroSource, forceDark: Bool, dismissed: (() -> Void)?) -> ViewController {
        var modal = true
        if case .settings = source {
            modal = false
        }
        let controller = PremiumIntroScreen(context: context, source: self.mapIntroSource(source: source), modal: modal, forceDark: forceDark)
        controller.wasDismissed = dismissed
        return controller
    }
    
    public func makePremiumIntroController(sharedContext: SharedAccountContext, engine: TelegramEngineUnauthorized, inAppPurchaseManager: InAppPurchaseManager, source: PremiumIntroSource, proceed: (() -> Void)?) -> ViewController {
        var modal = true
        if case .settings = source {
            modal = false
        }
        let controller = PremiumIntroScreen(screenContext: .sharedContext(sharedContext, engine, inAppPurchaseManager), source: self.mapIntroSource(source: source), modal: modal)
        controller.customProceed = proceed
        return controller
    }
    
    public func makePremiumDemoController(context: AccountContext, subject: PremiumDemoSubject, forceDark: Bool, action: @escaping () -> Void, dismissed: (() -> Void)?) -> ViewController {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        var buttonText: String = presentationData.strings.Common_OK
        let mappedSubject: PremiumDemoScreen.Subject
        switch subject {
        case .doubleLimits:
            mappedSubject = .doubleLimits
        case .moreUpload:
            mappedSubject = .moreUpload
        case .fasterDownload:
            mappedSubject = .fasterDownload
        case .voiceToText:
            mappedSubject = .voiceToText
        case .noAds:
            mappedSubject = .noAds
        case .uniqueReactions:
            mappedSubject = .uniqueReactions
        case .premiumStickers:
            mappedSubject = .premiumStickers
        case .advancedChatManagement:
            mappedSubject = .advancedChatManagement
        case .profileBadge:
            mappedSubject = .profileBadge
        case .animatedUserpics:
            mappedSubject = .animatedUserpics
        case .appIcons:
            mappedSubject = .appIcons
        case .animatedEmoji:
            mappedSubject = .animatedEmoji
        case .emojiStatus:
            mappedSubject = .emojiStatus
        case .translation:
            mappedSubject = .translation
        case .stories:
            mappedSubject = .stories
            buttonText = presentationData.strings.Story_PremiumUpgradeStoriesButton
        case .colors:
            mappedSubject = .colors
        case .wallpapers:
            mappedSubject = .wallpapers
        case .messageTags:
            mappedSubject = .messageTags
        case .lastSeen:
            mappedSubject = .lastSeen
        case .messagePrivacy:
            mappedSubject = .messagePrivacy
        case .folderTags:
            mappedSubject = .folderTags
        case .messageEffects:
            mappedSubject = .messageEffects
        case .todo:
            mappedSubject = .todo
        case .copyProtection:
            mappedSubject = .copyProtection
        case .aiTools:
            mappedSubject = .aiTools
        case .richText:
            mappedSubject = .richText
        case .business:
            mappedSubject = .business
            buttonText = presentationData.strings.Chat_EmptyStateIntroFooterPremiumActionButton
        default:
            mappedSubject = .doubleLimits
        }
        
        switch mappedSubject {
        case .stories, .business, .doubleLimits:
            let controller = PremiumLimitsListScreen(context: context, subject: mappedSubject, source: .other, order: [mappedSubject.perk], buttonText: buttonText, isPremium: false, forceDark: forceDark)
            controller.action = action
            if let dismissed {
                controller.disposed = dismissed
            }
            return controller
        default:
            return PremiumDemoScreen(context: context, subject: mappedSubject, forceDark: forceDark, action: action)
        }
    }
    
    public func makePremiumLimitController(context: AccountContext, subject: PremiumLimitSubject, count: Int32, forceDark: Bool, cancel: @escaping () -> Void, action: @escaping () -> Bool) -> ViewController {
        let mappedSubject: PremiumLimitScreen.Subject
        switch subject {
        case .folders:
            mappedSubject = .folders
        case .chatsPerFolder:
            mappedSubject = .chatsPerFolder
        case .pins:
            mappedSubject = .pins
        case .files:
            mappedSubject = .files
        case .accounts:
            mappedSubject = .accounts
        case .linksPerSharedFolder:
            mappedSubject = .linksPerSharedFolder
        case .membershipInSharedFolders:
            mappedSubject = .membershipInSharedFolders
        case .channels:
            mappedSubject = .channels
        case .expiringStories:
            mappedSubject = .expiringStories
        case .multiStories:
            mappedSubject = .multiStories
        case .storiesWeekly:
            mappedSubject = .storiesWeekly
        case .storiesMonthly:
            mappedSubject = .storiesMonthly
        case let .storiesChannelBoost(peer, isCurrent, level, currentLevelBoosts, nextLevelBoosts, link, myBoostCount, canBoostAgain):
            mappedSubject = .storiesChannelBoost(peer: peer, boostSubject: .stories, isCurrent: isCurrent, level: level, currentLevelBoosts: currentLevelBoosts, nextLevelBoosts: nextLevelBoosts, link: link, myBoostCount: myBoostCount, canBoostAgain: canBoostAgain)
        }
        return PremiumLimitScreen(context: context, subject: mappedSubject, count: count, forceDark: forceDark, cancel: cancel, action: action)
    }
    
    public func makeStarsGiftController(context: AccountContext, birthdays: [EnginePeer.Id: TelegramBirthday]?, completion: @escaping (([EnginePeer.Id]) -> Void)) -> ViewController {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }

        var presentBirthdayPickerImpl: (() -> Void)?
        let starsMode: ContactSelectionControllerMode = .starsGifting(birthdays: birthdays, hasActions: false, showSelf: false, selfSubtitle: nil)
    
        let contactOptions: Signal<[ContactListAdditionalOption], NoError> = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Birthday(id: context.account.peerId))
        |> map { birthday in
            if birthday == nil {
                return [ContactListAdditionalOption(
                    title: presentationData.strings.Premium_Gift_ContactSelection_AddBirthday,
                    icon: .generic(UIImage(bundleImageName: "Contact List/AddBirthdayIcon")!),
                    action: {
                        presentBirthdayPickerImpl?()
                    },
                    clearHighlightAutomatically: true
                )]
            } else {
                return []
            }
        }
        |> deliverOnMainQueue
        
        let options = Promise<[StarsGiftOption]>()
        options.set(context.engine.payments.starsGiftOptions(peerId: nil))
        let controller = context.sharedContext.makeContactSelectionController(ContactSelectionControllerParams(
            context: context,
            mode: starsMode,
            autoDismiss: false,
            title: { strings in return strings.Stars_Purchase_GiftStars },
            options: contactOptions
        ))
        let _ = (controller.result
        |> deliverOnMainQueue).start(next: { result in
            if let (peers, _, _, _, _, _) = result, let contactPeer = peers.first, case let .peer(peer, _, _) = contactPeer {
                completion([peer.id])
            }
        })
                              
        presentBirthdayPickerImpl = { [weak controller] in
            guard let controller else {
                return
            }
            let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupBirthday.id).startStandalone()
                    
            let settingsPromise: Promise<AccountPrivacySettings?>
            if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface, let current = rootController.getPrivacySettings() {
                settingsPromise = current
            } else {
                settingsPromise = Promise()
                settingsPromise.set(.single(nil) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
            }
            let birthdayController = BirthdayPickerScreen(context: context, settings: settingsPromise.get(), openSettings: { [controller] in
                context.sharedContext.makeBirthdayPrivacyController(context: context, settings: settingsPromise, openedFromBirthdayScreen: true, present: { [weak controller] c in
                    controller?.push(c)
                })
            }, completion: { [weak controller] value in
                let _ = context.engine.accountData.updateBirthday(birthday: value).startStandalone()
                
                controller?.present(UndoOverlayController(presentationData: presentationData, content: .actionSucceeded(title: nil, text: presentationData.strings.Birthday_Added, cancel: nil, destructive: false), elevatedLayout: false, action: { _ in
                    return true
                }), in: .current)
            })
            controller.push(birthdayController)
        }
        
        return controller
    }
    
    public func makePremiumGiftController(context: AccountContext, source: PremiumGiftSource, completion: (([EnginePeer.Id]) -> Signal<Never, TransferStarGiftError>)?, withdraw: ((StarGiftReference, Bool, String?) -> Signal<Never, WithdrawStarGiftError>)?) -> ViewController {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }

        var presentExportAlertImpl: (() -> Void)?
        var presentTransferAlertImpl: ((EnginePeer) -> Void)?
        var presentDepositAlertImpl: (() -> Void)?
        
        var presentBirthdayPickerImpl: (() -> Void)?
        var mode: ContactSelectionControllerMode = .generic
        var currentBirthdays: [EnginePeer.Id: TelegramBirthday]?
        
        if case let .starGiftTransfer(birthdays, _, _, _, _, showSelf, _) = source {
            mode = .starsGifting(birthdays: birthdays, hasActions: false, showSelf: showSelf, selfSubtitle: presentationData.strings.Premium_Gift_ContactSelection_TransferSelf)
            currentBirthdays = birthdays
        } else if case let .starGiftDeposit(birthdays, _) = source {
            mode = .starsGifting(birthdays: birthdays, hasActions: false, showSelf: false, selfSubtitle: nil)
            currentBirthdays = birthdays
        } else if case let .chatList(birthdays) = source {
            mode = .starsGifting(birthdays: birthdays, hasActions: true, showSelf: true, selfSubtitle: presentationData.strings.Premium_Gift_ContactSelection_BuySelf)
            currentBirthdays = birthdays
        } else if case let .settings(birthdays) = source {
            mode = .starsGifting(birthdays: birthdays, hasActions: true, showSelf: true, selfSubtitle: presentationData.strings.Premium_Gift_ContactSelection_BuySelf)
            currentBirthdays = birthdays
        } else if case .collectibles = source {
            mode = .starsGifting(birthdays: nil, hasActions: true, showSelf: true, selfSubtitle: presentationData.strings.Premium_Gift_ContactSelection_BuySelf)
        } else {
            mode = .starsGifting(birthdays: nil, hasActions: true, showSelf: false, selfSubtitle: nil)
        }
        
        var allowChannelsInSearch = false
        var isChannelGift = false
        let contactOptions: Signal<[ContactListAdditionalOption], NoError>
        if case let .starGiftTransfer(_, reference, _, _, canExportDate, _, _) = source {
            allowChannelsInSearch = true
            if case let .peer(peerId, _) = reference, peerId.namespace == Namespaces.Peer.CloudChannel {
                isChannelGift = true
            }
            var subtitle: String?
            if let canExportDate {
                let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                if currentTime > canExportDate {
                    subtitle = nil
                } else {
                    let delta = canExportDate - currentTime
                    let days: Int32 = Int32(ceil(Float(delta) / 86400.0))
                    let daysString = presentationData.strings.Gift_Transfer_SendUnlocks_Days(days)
                    subtitle = presentationData.strings.Gift_Transfer_SendUnlocks(daysString).string
                }
                contactOptions = .single([
                    ContactListAdditionalOption(
                        title: context.walletContext?.stateValue.walletAddress != nil ? presentationData.strings.Gift_Transfer_MoveToWallet : presentationData.strings.Gift_Transfer_SendViaBlockchain,
                        subtitle: subtitle,
                        icon: .generic(context.walletContext?.stateValue.walletAddress != nil ? walletMoveActionIcon("Wallet/MoveToWallet")! : UIImage(bundleImageName: "Item List/Ton")!),
                        style: .generic,
                        action: {
                            presentExportAlertImpl?()
                        },
                        clearHighlightAutomatically: true
                    )
                ])
            } else {
                contactOptions = .single([])
            }
        } else if case .starGiftDeposit = source {
            allowChannelsInSearch = true
            contactOptions = .single([
                ContactListAdditionalOption(
                    title: presentationData.strings.Gift_Transfer_MoveToGifts,
                    icon: .generic(walletMoveActionIcon("Wallet/MoveToGifts")!),
                    style: .generic,
                    action: {
                        presentDepositAlertImpl?()
                    },
                    clearHighlightAutomatically: true
                )
            ])
        } else if currentBirthdays != nil || "".isEmpty {
            contactOptions = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Birthday(id: context.account.peerId))
            |> map { birthday in
                if birthday == nil {
                    return [ContactListAdditionalOption(
                        title: presentationData.strings.Premium_Gift_ContactSelection_AddBirthday,
                        icon: .generic(UIImage(bundleImageName: "Contact List/AddBirthdayIcon")!),
                        action: {
                            presentBirthdayPickerImpl?()
                        },
                        clearHighlightAutomatically: true
                    )]
                } else {
                    return []
                }
            }
            |> deliverOnMainQueue
        } else {
            contactOptions = .single([])
        }
        
        var openProfileImpl: ((EnginePeer) -> Void)?
        var sendMessageImpl: ((EnginePeer) -> Void)?
        
        let title: String
        if case .starGiftTransfer = source {
            title = presentationData.strings.Gift_Transfer_Title
        } else if case .starGiftDeposit = source {
            title = presentationData.strings.Gift_Transfer_Title
        } else if case .collectibles = source {
            title = presentationData.strings.Gift_Options_Gift_Title
        } else {
            title = presentationData.strings.Gift_PremiumOrStars_Title
        }
        
        let options = Promise<[PremiumGiftCodeOption]>()
        options.set(context.engine.payments.premiumGiftCodeOptions(peerId: nil))
        let controller = context.sharedContext.makeContactSelectionController(ContactSelectionControllerParams(
            context: context,
            mode: mode,
            autoDismiss: false,
            title: { _ in return title },
            options: contactOptions,
            allowChannelsInSearch: allowChannelsInSearch,
            openProfile: { peer in
                openProfileImpl?(peer)
            },
            sendMessage: { peer in
                sendMessageImpl?(peer)
            }
        ))
        controller.navigationPresentation = .modal
        
        let _ = (combineLatest(
            queue: Queue.mainQueue(),
            controller.result,
            options.get() |> distinctUntilChanged
        )).startStandalone(next: { [weak controller] result, options in
            if let (peers, _, _, _, _, _) = result, let contactPeer = peers.first, case let .peer(peer, _, _) = contactPeer, let starsContext = context.starsContext {
                if case .starGiftTransfer = source {
                    presentTransferAlertImpl?(peer)
                } else if case .starGiftDeposit = source {
                    presentTransferAlertImpl?(peer)
                } else {
                    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.DisallowedGifts(id: peer.id))
                    |> deliverOnMainQueue).start(next: { disallowedGifts in
                        if let disallowedGifts, disallowedGifts == TelegramDisallowedGifts.All && peer.id != context.account.peerId {
                            let alertController = textAlertController(context: context, title: nil, text: presentationData.strings.Gift_Send_GiftsDisallowed(peer.compactDisplayTitle).string, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
                            controller?.present(alertController, in: .window(.root))
                            return
                        }
                        let premiumOptions = options.filter { $0.users == 1 }.map { CachedPremiumGiftOption(months: $0.months, currency: $0.currency, amount: $0.amount, botUrl: "", storeProductId: $0.storeProductId) }
                        let collectiblesOnly: Bool
                        if case .collectibles = source {
                            collectiblesOnly = true
                        } else {
                            collectiblesOnly = false
                        }
                        let giftController = GiftOptionsScreen(context: context, starsContext: starsContext, peerId: peer.id, premiumOptions: premiumOptions, hasBirthday: currentBirthdays?[peer.id] != nil, collectiblesOnly: collectiblesOnly)
                        giftController.navigationPresentation = .modal
                        controller?.push(giftController)
                    })
                }
            }
        })
        
        sendMessageImpl = { [weak self, weak controller] peer in
            guard let self, let controller, let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            self.navigateToChatController(
                NavigateToChatControllerParams(
                    navigationController: navigationController,
                    context: context,
                    chatLocation: .peer(peer)
                )
            )
        }
        
        openProfileImpl = { [weak self, weak controller] peer in
            guard let self, let controller else {
                return
            }
            // The screen is replaced once the profile's local data is read.
            Task { @MainActor [weak controller] in
                self.pushPeerInfoController(context: context, peer: peer, avatarInitiallyExpanded: peer.smallProfileImage != nil, source: controller, push: { [weak controller] infoController in
                    controller?.replace(with: infoController)
                })
            }
        }
        
        presentBirthdayPickerImpl = { [weak controller] in
            guard let controller else {
                return
            }
            let _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: ServerProvidedSuggestion.setupBirthday.id).startStandalone()
                    
            let settingsPromise: Promise<AccountPrivacySettings?>
            if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface, let current = rootController.getPrivacySettings() {
                settingsPromise = current
            } else {
                settingsPromise = Promise()
                settingsPromise.set(.single(nil) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
            }
            let birthdayController = BirthdayPickerScreen(context: context, settings: settingsPromise.get(), openSettings: { [controller] in
                context.sharedContext.makeBirthdayPrivacyController(context: context, settings: settingsPromise, openedFromBirthdayScreen: true, present: { [weak controller] c in
                    controller?.push(c)
                })
            }, completion: { [weak controller] value in
                let _ = context.engine.accountData.updateBirthday(birthday: value).startStandalone()
                
                controller?.present(UndoOverlayController(presentationData: presentationData, content: .actionSucceeded(title: nil, text: presentationData.strings.Birthday_Added, cancel: nil, destructive: false), elevatedLayout: false, action: { _ in
                    return true
                }), in: .current)
            })
            controller.push(birthdayController)
        }
        
        presentExportAlertImpl = { [weak controller] in
            guard let controller, case let .starGiftTransfer(_, reference, gift, _, canExportDate, _, savedToProfile) = source, let canExportDate else {
                return
            }
            let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            if currentTime > canExportDate, let walletAddress = context.walletContext?.stateValue.walletAddress, let navigationController = controller.navigationController as? NavigationController {
                controller.view.window?.endEditing(true)
                navigationController.setViewControllers(navigationController.viewControllers.filter { $0 !== controller }, animated: true)
                guard let giftController = navigationController.viewControllers.last as? ViewController else {
                    return
                }
                let alertController = giftMoveToWalletAlertController(context: context, address: walletAddress, keepOnProfile: savedToProfile, commit: { [weak giftController, weak navigationController] keepOnProfile in
                    requestGiftMoveToWallet(context: context, reference: reference, keepOnProfile: keepOnProfile, withdraw: withdraw, present: { [weak giftController] c in
                        giftController?.present(c, in: .window(.root))
                    }, completion: { [weak giftController, weak navigationController] in
                        guard let navigationController else {
                            return
                        }
                        if let giftViewScreen = giftController as? GiftViewScreen {
                            giftViewScreen.dismissAnimated()
                        } else {
                            navigationController.setViewControllers(navigationController.viewControllers.filter { !($0 is GiftViewScreen) }, animated: true)
                        }
                        
                        Queue.mainQueue().after(0.4) {
                            presentGiftMovedToast(context: context, navigationController: navigationController, gift: gift, toWallet: true)
                        }
                    })
                })
                giftController.present(alertController, in: .window(.root))
            } else if currentTime > canExportDate {
                let alertController = giftWithdrawAlertController(context: context, gift: gift, commit: { [weak controller] in
                    requestGiftWithdrawalUrl(context: context, reference: reference, present: { [weak controller] c, _ in
                        controller?.present(c, in: .window(.root))
                    }, completion: { [weak controller] url in
                        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                        context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: url, forceExternal: true, presentationData: presentationData, navigationController: nil, dismissInput: {})
                        
                        guard let controller, let navigationController = controller.navigationController as? NavigationController else {
                            return
                        }
                        var controllers = navigationController.viewControllers
                        controllers = controllers.filter { !($0 is ContactSelectionController) }
                        navigationController.setViewControllers(controllers, animated: true)
                    })
                })
                controller.present(alertController, in: .window(.root))
            } else {
                let delta = canExportDate - currentTime
                let days: Int32 = Int32(ceil(Float(delta) / 86400.0))
                let daysString = presentationData.strings.Gift_Transfer_UnlockPending_Text_Days(days)
                let title = presentationData.strings.Gift_Transfer_UnlockPending_Title
                let text = presentationData.strings.Gift_Transfer_UnlockPending_Text(daysString).string
                let alertController = textAlertController(context: context, title: title, text: text, actions: [
                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                ])
                controller.present(alertController, in: .window(.root))
            }
        }
        
        let optionsPromise = Promise<[StarsTopUpOption]?>(nil)
        if let state = context.starsContext?.currentState, state.balance < StarsAmount(value: 100, nanos: 0) {
            optionsPromise.set(context.engine.payments.starsTopUpOptions()
            |> map(Optional.init))
        }
        
        presentDepositAlertImpl = { [weak controller] in
            guard let controller, case let .starGiftDeposit(_, gift) = source else {
                return
            }
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> deliverOnMainQueue).start(next: { [weak controller] peer in
                guard let controller, let peer, let navigationController = controller.navigationController as? NavigationController else {
                    return
                }
                controller.view.window?.endEditing(true)
                navigationController.setViewControllers(navigationController.viewControllers.filter { $0 !== controller }, animated: true)
                guard let giftController = navigationController.viewControllers.last as? ViewController else {
                    return
                }
                // The alert stays up with a progress on its button until the deposit is submitted, then closes with the gift screen.
                let alertController = giftMoveToProfileAlertController(context: context, peer: peer, networkFee: giftDepositNetworkFee(context: context, gift: gift), commitWithProgress: { [weak giftController, weak navigationController] done in
                    guard let completion else {
                        done()
                        return
                    }
                    let _ = (completion([context.account.peerId])
                    |> deliverOnMainQueue).startStandalone(error: { [weak giftController] _ in
                        done()
                        let alertController = textAlertController(context: context, title: nil, text: presentationData.strings.Gift_Send_ErrorUnknown, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})])
                        giftController?.present(alertController, in: .window(.root))
                    }, completed: { [weak giftController, weak navigationController] in
                        done()
                        guard let navigationController else {
                            return
                        }
                        if let giftViewScreen = giftController as? GiftViewScreen {
                            giftViewScreen.dismissAnimated()
                        }
                        Queue.mainQueue().after(0.4) {
                            presentGiftMovedToast(context: context, navigationController: navigationController, gift: gift, toWallet: false)
                        }
                    })
                })
                giftController.present(alertController, in: .window(.root))
            })
        }
        
        presentTransferAlertImpl = { [weak controller] peer in
            let gift: StarGift.UniqueGift
            let transferStars: Int64
            if case let .starGiftTransfer(_, _, transferGift, transferGiftStars, _, _, _) = source {
                gift = transferGift
                transferStars = transferGiftStars
            } else if case let .starGiftDeposit(_, depositGift) = source {
                gift = depositGift
                transferStars = 0
            } else {
                return
            }
            guard let controller else {
                return
            }
            controller.view.window?.endEditing(true)
            
            var dismissAlertImpl: (() -> Void)?
            let alertController = giftTransferAlertController(
                context: context,
                gift: gift,
                peer: peer,
                transferStars: transferStars,
                navigationController: controller.navigationController as? NavigationController,
                commit: { [weak controller] in
                    let proceed: (Bool) -> Void = { waitForTopUp in
                        guard let controller, let navigationController = controller.navigationController as? NavigationController else {
                            return
                        }
                        
                        if let completion {
                            let _ = (completion([peer.id])
                            |> deliverOnMainQueue).startStandalone(error: { [weak navigationController] error in
                                guard let navigationController else {
                                    return
                                }
                                dismissAlertImpl?()
                                
                                var errorText: String?
                                switch error {
                                case .disallowedStarGift:
                                    errorText = presentationData.strings.Gift_Send_ErrorDisallowed(peer.compactDisplayTitle).string
                                default:
                                    errorText = presentationData.strings.Gift_Send_ErrorUnknown
                                }
                                
                                if let errorText = errorText {
                                    let alertController = textAlertController(context: context, title: nil, text: errorText, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})], parseMarkdown: true)
                                    if let lastController = navigationController.viewControllers.last as? ViewController {
                                        lastController.present(alertController, in: .window(.root))
                                    }
                                }
                            }, completed: { [weak navigationController] in
                                guard let navigationController else {
                                    return
                                }
                                dismissAlertImpl?()

                                // The stack edit and its follow-ups. A channel's profile (its Gifts) is appended: then
                                // they wait for the profile's local data.
                                func editStack(navigationController: NavigationController, profileController: ViewController?) {
                                    var controllers = navigationController.viewControllers
                                    controllers = controllers.filter { !($0 is ContactSelectionController) }
                                    if !isChannelGift {
                                        if peer.id.namespace == Namespaces.Peer.CloudChannel {
                                            if let profileController {
                                                controllers.append(profileController)
                                            }
                                        } else {
                                            var foundController = false
                                            for controller in controllers.reversed() {
                                                if let chatController = controller as? ChatController, case .peer(id: peer.id) = chatController.chatLocation {
                                                    chatController.hintPlayNextOutgoingGift()
                                                    foundController = true
                                                    break
                                                }
                                            }
                                            if !foundController {
                                                let chatController = context.sharedContext.makeChatController(context: context, chatLocation: .peer(id: peer.id), subject: nil, botStart: nil, mode: .standard(.default), params: nil)
                                                chatController.hintPlayNextOutgoingGift()
                                                controllers.append(chatController)
                                            }
                                        }
                                    }
                                    navigationController.setViewControllers(controllers, animated: true)
                                
                                    Queue.mainQueue().after(0.3) {
                                        let tooltipController = UndoOverlayController(
                                            presentationData: presentationData,
                                            content: .forward(savedMessages: false, text: presentationData.strings.Gift_Transfer_Success("\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: presentationData.dateTimeFormat))", peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)).string),
                                            elevatedLayout: false,
                                            action: { _ in return true }
                                        )
                                        if let lastController = navigationController.viewControllers.last as? ViewController {
                                            lastController.present(tooltipController, in: .window(.root))
                                        }
                                    
                                        Queue.mainQueue().after(0.5) {
                                            var controllers = navigationController.viewControllers
                                            controllers = controllers.filter { !($0 is GiftViewScreen) }
                                            navigationController.setViewControllers(controllers, animated: false)
                                        }
                                    }
                                }
                                if !isChannelGift && peer.id.namespace == Namespaces.Peer.CloudChannel {
                                    Task { @MainActor [weak navigationController] in
                                        let profileController = await context.sharedContext.makePeerInfoController(context: context, updatedPresentationData: nil, peer: peer, mode: .gifts, avatarInitiallyExpanded: false, fromChat: false, requestsContext: nil)
                                        guard let navigationController else {
                                            return
                                        }
                                        editStack(navigationController: navigationController, profileController: profileController)
                                    }
                                } else {
                                    editStack(navigationController: navigationController, profileController: nil)
                                }
                            })
                        }
                    }
                    
                    if transferStars > 0, let starsContext = context.starsContext, let starsState = starsContext.currentState {
                        if starsState.balance < StarsAmount(value: transferStars, nanos: 0) {
                            let _ = (optionsPromise.get()
                            |> filter { $0 != nil }
                            |> take(1)
                            |> deliverOnMainQueue).startStandalone(next: { [weak controller] options in
                                let purchaseController = context.sharedContext.makeStarsPurchaseScreen(
                                    context: context,
                                    starsContext: starsContext,
                                    options: options ?? [],
                                    purpose: .transferStarGift(requiredStars: transferStars),
                                    targetPeerId: nil,
                                    customTheme: nil,
                                    completion: { stars in
                                        starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                                        proceed(true)
                                    }
                                )
                                controller?.push(purchaseController)
                            })
                        } else {
                            proceed(false)
                        }
                    } else {
                        proceed(false)
                    }
                }
            )
            controller.present(alertController, in: .current)
            
            dismissAlertImpl = { [weak alertController] in
                alertController?.dismiss()
            }
        }
        
        return controller
    }
    
    public func makeGiftOptionsController(context: AccountContext, peerId: EnginePeer.Id, premiumOptions: [CachedPremiumGiftOption], hasBirthday: Bool, completion: (() -> Void)?) -> ViewController {
        guard let starsContext = context.starsContext else {
            fatalError()
        }
        let controller = GiftOptionsScreen(context: context, starsContext: starsContext, peerId: peerId, premiumOptions: premiumOptions, hasBirthday: hasBirthday, completion: completion)
        controller.navigationPresentation = .modal
        return controller
    }
    
    public func makeGiftCollectiblesController(context: AccountContext, peerId: EnginePeer.Id, collectiblesOnly: Bool) -> ViewController {
        guard let starsContext = context.starsContext else {
            fatalError()
        }
        let controller = GiftOptionsScreen(context: context, starsContext: starsContext, peerId: peerId, premiumOptions: [], hasBirthday: false, opensCollectibles: true, collectiblesOnly: collectiblesOnly)
        controller.navigationPresentation = .modal
        return controller
    }
    
    public func makeGiftStoreController(context: AccountContext, peerId: EnginePeer.Id, gift: StarGift.Gift) -> ViewController {
        let controller = GiftStoreScreen(context: context, peerId: peerId, gift: gift)
        return controller
    }
    
    public func makeGiftMarketController(context: AccountContext, linkParameters: [String: String]?) -> ViewController {
        return GiftStoreScreen(context: context, mode: .market, marketLinkParameters: linkParameters)
    }
    
    public func makePremiumPrivacyControllerController(context: AccountContext, subject: PremiumPrivacySubject, peerId: EnginePeer.Id) -> ViewController {
        let mappedSubject: PremiumPrivacyScreen.Subject
        let introSource: PremiumIntroSource
        
        switch subject {
        case .presence:
            mappedSubject = .presence
            introSource = .presence
        case .readTime:
            mappedSubject = .readTime
            introSource = .presence
        }
        
        var actionImpl: (() -> Void)?
        var openPremiumIntroImpl: (() -> Void)?
        
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let controller = PremiumPrivacyScreen(
            context: context,
            peerId: peerId,
            subject: mappedSubject,
            action: {
                actionImpl?()
            }, openPremiumIntro: {
                openPremiumIntroImpl?()
            }
        )
        actionImpl = { [weak controller] in
            guard let parentController = controller, let navigationController = parentController.navigationController as? NavigationController else {
                return
            }
            
            let currentPrivacy = Promise<AccountPrivacySettings>()
            currentPrivacy.set(context.engine.privacy.requestAccountPrivacySettings())
            
            let tooltipText: String
            
            switch subject {
            case .presence:
                tooltipText = presentationData.strings.Settings_Privacy_LastSeenRevealedToast
                
                let _ = (currentPrivacy.get()
                |> take(1)
                |> mapToSignal { current in
                    let presence = current.presence
                    var disabledFor: [EnginePeer.Id: SelectivePrivacyPeer] = [:]
                    switch presence {
                    case let .enableEveryone(disabledForValue), let .enableContacts(_, disabledForValue, _, _):
                        disabledFor = disabledForValue
                    default:
                        break
                    }
                    disabledFor.removeValue(forKey: peerId)
                    
                    return context.engine.privacy.updateSelectiveAccountPrivacySettings(type: .presence, settings: .enableEveryone(disableFor: disabledFor))
                }
                |> deliverOnMainQueue).startStandalone(completed: { [weak navigationController] in
                    let _ = context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId).startStandalone()
                    
                    if let parentController = navigationController?.viewControllers.last as? ViewController {
                        parentController.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: tooltipText, timeout: 4.0, customUndoText: nil), elevatedLayout: false, action: { _ in
                            return true
                        }), in: .window(.root))
                    }
                })
            case .readTime:
                tooltipText = presentationData.strings.Settings_Privacy_MessageReadTimeRevealedToast
                
                let _ = (currentPrivacy.get()
                |> take(1)
                |> mapToSignal { current in
                    var settings = current.globalSettings
                    settings.hideReadTime = false
                    return context.engine.privacy.updateGlobalPrivacySettings(settings: settings)
                }
                |> deliverOnMainQueue).startStandalone(completed: { [weak navigationController] in
                    if let parentController = navigationController?.viewControllers.last as? ViewController {
                        parentController.present(UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: tooltipText, timeout: 4.0, customUndoText: nil), elevatedLayout: false, action: { _ in
                            return true
                        }), in: .window(.root))
                    }
                })
            }
        }
        openPremiumIntroImpl = { [weak controller] in
            guard let parentController = controller else {
                return
            }
            let controller = context.sharedContext.makePremiumIntroController(context: context, source: introSource, forceDark: false, dismissed: nil)
            parentController.push(controller)
        }
                
        return controller
    }
    
    public func makePremiumBoostLevelsController(context: AccountContext, peerId: EnginePeer.Id, subject: BoostSubject, boostStatus: ChannelBoostStatus, myBoostStatus: MyBoostStatus, forceDark: Bool, openStats: (() -> Void)?) -> ViewController {
        let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
        
        var pushImpl: ((ViewController) -> Void)?
        var dismissImpl: (() -> Void)?
        let controller = PremiumBoostLevelsScreen(
            context: context,
            peerId: peerId,
            mode: .owner(subject: subject),
            status: boostStatus,
            myBoostStatus: myBoostStatus,
            openStats: openStats,
            openGift: premiumConfiguration.giveawayGiftsPurchaseAvailable ? {
                var updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?
                if forceDark {
                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkColorPresentationTheme)
                    updatedPresentationData = (presentationData, .single(presentationData))
                }
                let controller = createGiveawayController(context: context, updatedPresentationData: updatedPresentationData, peerId: peerId, subject: .generic)
                pushImpl?(controller)
                
                Queue.mainQueue().after(0.4) {
                    dismissImpl?()
                }
            } : nil,
            forceDark: forceDark
        )
        pushImpl = { [weak controller] c in
            controller?.push(c)
        }
        dismissImpl = { [weak controller] in
            if let controller, let navigationController = controller.navigationController as? NavigationController {
                navigationController.setViewControllers(navigationController.viewControllers.filter { !($0 is PremiumBoostLevelsScreen) }, animated: false)
            }
        }
        return controller
    }
    
    public func makeStickerPackScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, mainStickerPack: StickerPackReference, stickerPacks: [StickerPackReference], loadedStickerPacks: [LoadedStickerPack], actionTitle: String?, isEditing: Bool, expandIfNeeded: Bool, parentNavigationController: NavigationController?, sendSticker: ((FileMediaReference, UIView?, CGRect?) -> Bool)?, actionPerformed: (([StickerPackScreenActionResult]) -> Void)?) -> ViewController {
        return StickerPackScreen(context: context, updatedPresentationData: updatedPresentationData, mainStickerPack: mainStickerPack, stickerPacks: stickerPacks, loadedStickerPacks: loadedStickerPacks, actionTitle: actionTitle, isEditing: isEditing, expandIfNeeded: expandIfNeeded, parentNavigationController: parentNavigationController, sendSticker: sendSticker, actionPerformed: { actions in
            guard let actionPerformed = actionPerformed else {
                return
            }
            actionPerformed(actions.map { info, items, action in
                let mappedAction: StickerPackScreenActionKind
                switch action {
                case .add:
                    mappedAction = .add
                case let .remove(positionInList):
                    mappedAction = .remove(positionInList: positionInList)
                }
                return StickerPackScreenActionResult(info: info, items: items, action: mappedAction)
            })
        })
    }
    
    public func makeBotPreviewEditorScreen(context: AccountContext, source: Any?, target: Stories.PendingTarget, transitionArguments: (UIView, CGRect, UIImage?)?, transitionOut: @escaping () -> BotPreviewEditorTransitionOut?, externalState: MediaEditorTransitionOutExternalState, completion: @escaping (MediaEditorScreenResult, @escaping (@escaping () -> Void) -> Void) -> Void, cancelled: @escaping () -> Void) -> ViewController {
        let subject: Signal<MediaEditorScreenImpl.Subject?, NoError>
        if let asset = source as? PHAsset {
            subject = .single(.asset(asset))
        } else if let image = source as? UIImage {
            subject = .single(.image(image: image, dimensions: PixelDimensions(image.size), additionalImage: nil, additionalImagePosition: .bottomRight, fromCamera: false))
        } else {
            subject = .single(.empty(PixelDimensions(width: 1080, height: 1920)))
        }
        let editorController = MediaEditorScreenImpl(
            context: context,
            mode: .botPreview,
            subject: subject,
            customTarget: nil,
            transitionIn: transitionArguments.flatMap { .gallery(
                MediaEditorScreenImpl.TransitionIn.GalleryTransitionIn(
                    sourceView: $0.0,
                    sourceRect: $0.1,
                    sourceImage: $0.2
                )
            ) },
            transitionOut: { finished, isNew in
                if !finished, let transitionArguments {
                    return MediaEditorScreenImpl.TransitionOut(
                        destinationView: transitionArguments.0,
                        destinationRect: transitionArguments.0.bounds,
                        destinationCornerRadius: 0.0
                    )
                } else if finished, let transitionOut = transitionOut(), let destinationView = transitionOut.destinationView {
                    return MediaEditorScreenImpl.TransitionOut(
                        destinationView: destinationView,
                        destinationRect: transitionOut.destinationRect,
                        destinationCornerRadius: transitionOut.destinationCornerRadius,
                        completion: transitionOut.completion
                    )
                }
                return nil
            }, completion: { results, commit in
                completion(results.first!, commit)
            } as ([MediaEditorScreenImpl.Result], @escaping (@escaping () -> Void) -> Void) -> Void
        )
        editorController.cancelled = { _ in
            cancelled()
        }
        return editorController
    }
    
    public func makeStickerEditorScreen(context: AccountContext, source: Any?, mode: StickerEditorMode, transitionArguments: (UIView, CGRect, UIImage?)?, completion: @escaping (TelegramMediaFile, [String], @escaping () -> Void) -> Void, cancelled: @escaping () -> Void) -> ViewController {
        let subject: Signal<MediaEditorScreenImpl.Subject?, NoError>
        var mappedMode: MediaEditorScreenImpl.Mode.StickerEditorMode
        var fromCamera = false
        if let (file, emoji) = source as? (TelegramMediaFile, [String]) {
            subject = .single(.sticker(file, emoji))
        } else if let asset = source as? PHAsset {
            subject = .single(.asset(asset))
        } else if let image = source as? UIImage {
            subject = .single(.image(image: image, dimensions: PixelDimensions(image.size), additionalImage: nil, additionalImagePosition: .bottomRight, fromCamera: false))
        } else if let source = source as? Signal<CameraScreenImpl.Result, NoError> {
            subject = source
            |> map { value -> MediaEditorScreenImpl.Subject? in
                switch value {
                case .pendingImage:
                    return nil
                case let .image(image):
                    return .image(image: image.image, dimensions: PixelDimensions(image.image.size), additionalImage: nil, additionalImagePosition: .topLeft, fromCamera: false)
                default:
                    return nil
                }
            }
            fromCamera = true
        } else {
            subject = .single(.empty(PixelDimensions(width: 1080, height: 1920)))
        }
        switch mode {
        case let .generic(canSend):
            mappedMode = .generic(canSend: canSend)
        case .addingToPack:
            mappedMode = .addingToPack
        case .editing:
            mappedMode = .editing
        case .businessIntro:
            mappedMode = .businessIntro
        }
        let editorController = MediaEditorScreenImpl(
            context: context,
            mode: .stickerEditor(mode: mappedMode),
            subject: subject,
            transitionIn: fromCamera ? .camera : transitionArguments.flatMap { .gallery(
                MediaEditorScreenImpl.TransitionIn.GalleryTransitionIn(
                    sourceView: $0.0,
                    sourceRect: $0.1,
                    sourceImage: $0.2
                )
            ) },
            transitionOut: { finished, isNew in
                if !finished, let transitionArguments {
                    return MediaEditorScreenImpl.TransitionOut(
                        destinationView: transitionArguments.0,
                        destinationRect: transitionArguments.0.bounds,
                        destinationCornerRadius: 0.0
                    )
                }
                return nil
            }, completion: { results, commit in
                if case let .sticker(file, emoji) = results.first?.media {
                    completion(file, emoji, {
                        commit({})
                    })
                } else {
                    commit({})
                }
            } as ([MediaEditorScreenImpl.Result], @escaping (@escaping () -> Void) -> Void) -> Void
        )
        editorController.cancelled = { _ in
            cancelled()
        }
        return editorController
    }
        
    public func makeStoryMediaEditorScreen(context: AccountContext, source: Any?, text: String?, link: (url: String, name: String?)?, remainingCount: Int32, completion: @escaping ([MediaEditorScreenResult], MediaEditorTransitionOutExternalState, @escaping (@escaping () -> Void) -> Void) -> Void) -> ViewController {
        let editorSubject: Signal<MediaEditorScreenImpl.Subject?, NoError>
        if let image = source as? UIImage {
            editorSubject = .single(.image(image: image, dimensions: PixelDimensions(image.size), additionalImage: nil, additionalImagePosition: .bottomRight, fromCamera: false))
        } else if let path = source as? String {
            editorSubject = .single(.video(videoPath: path, thumbnail: nil, mirror: false, additionalVideoPath: nil, additionalThumbnail: nil, dimensions: PixelDimensions(width: 1080, height: 1920), duration: 0.0, videoPositionChanges: [], additionalVideoPosition: .bottomRight, fromCamera: false))
        } else if let subjects = source as? [MediaEditorScreenImpl.Subject] {
            editorSubject = .single(.multiple(subjects))
        } else if let subjectValue = source as? MediaEditorScreenImpl.Subject {
            editorSubject = .single(subjectValue)
        } else {
            editorSubject = .single(.empty(PixelDimensions(width: 1080, height: 1920)))
        }
        
        let externalState = MediaEditorTransitionOutExternalState(
            storyTarget: nil,
            isForcedTarget: false,
            isPeerArchived: false,
            transitionOut: nil
        )
        
        let editorController = MediaEditorScreenImpl(
            context: context,
            mode: .storyEditor(remainingCount: remainingCount),
            subject: editorSubject,
            customTarget: nil,
            initialCaption: text.flatMap { NSAttributedString(string: $0) },
            initialLink: link,
            transitionIn: nil,
            transitionOut: { finished, isNew in
                if let externalTransitionOut = externalState.transitionOut {
                    if finished, let transitionOut = externalTransitionOut(externalState.storyTarget, false), let destinationView = transitionOut.destinationView {
                        return MediaEditorScreenImpl.TransitionOut(
                            destinationView: destinationView,
                            destinationRect: transitionOut.destinationRect,
                            destinationCornerRadius: transitionOut.destinationCornerRadius,
                            completion: transitionOut.completion
                        )
                    }
                }
                return nil
            }, completion: { results, commit in
                completion(results, externalState, commit)
            } as ([MediaEditorScreenImpl.Result], @escaping (@escaping () -> Void) -> Void) -> Void
        )
        return editorController
    }
    
    public func makeChatCameraScreen(context: AccountContext, parameters: ChatCameraScreenParameters, cameraHolder: Any?, transitionIn: CameraScreenTransitionIn?, transitionOut: @escaping (Bool) -> CameraScreenTransitionOut?, transitionedOut: (() -> Void)?) -> ViewController {
        let mappedTransitionIn = transitionIn.flatMap {
            if let sourceView = $0.sourceView {
                return CameraScreenImpl.TransitionIn(
                    sourceView: sourceView,
                    sourceRect: $0.sourceRect,
                    sourceCornerRadius: $0.sourceCornerRadius,
                    useFillAnimation: $0.useFillAnimation
                )
            } else {
                return nil
            }
        }
        let getCaptionPanelView = parameters.getCaptionPanelView
        let flowParameters = ChatCameraFlowParameters(
            camera: parameters.camera,
            peer: parameters.peer,
            isEditingMessage: parameters.isEditingMessage,
            mediaGrouping: parameters.mediaGrouping,
            initialCaption: parameters.initialCaption,
            hasSchedule: parameters.hasSchedule,
            sendPaidMessageStars: parameters.sendPaidMessageStars,
            getCaptionPanelView: {
                return getCaptionPanelView() as? TGCaptionPanelView
            },
            presentSchedulePicker: parameters.presentSchedulePicker,
            presentTimerPicker: parameters.presentTimerPicker
        )
        let completion = parameters.completion
        let controller = TelegramUI.makeChatCameraScreen(
            context: context,
            parameters: flowParameters,
            holder: cameraHolder as? CameraHolder,
            transitionIn: mappedTransitionIn,
            transitionOut: { value in
                return transitionOut(value).flatMap {
                    if let destinationView = $0.destinationView {
                        return CameraScreenImpl.TransitionOut(
                            destinationView: destinationView,
                            destinationRect: $0.destinationRect,
                            destinationCornerRadius: $0.destinationCornerRadius,
                            completion: $0.completion
                        )
                    } else {
                        return nil
                    }
                }
            },
            completion: { _, messages, count, silently, scheduleTime, sendParameters, getAnimatedTransitionSource, sendCompletion in
                completion(messages, count, silently, scheduleTime, sendParameters, getAnimatedTransitionSource, sendCompletion)
            }
        )
        if let transitionedOut {
            controller.transitionedOut = transitionedOut
        }
        return controller
    }

    public func makeCameraScreen(context: AccountContext, mode: CameraScreenMode, cameraHolder: Any?, transitionIn: CameraScreenTransitionIn?, transitionOut: @escaping (Bool) -> CameraScreenTransitionOut?, completion: @escaping (Any, @escaping () -> Void) -> Void, transitionedOut: (() -> Void)?) -> ViewController {
        let mappedTransitionIn = transitionIn.flatMap {
            if let sourceView = $0.sourceView {
                return CameraScreenImpl.TransitionIn(
                    sourceView: sourceView,
                    sourceRect: $0.sourceRect,
                    sourceCornerRadius: $0.sourceCornerRadius,
                    useFillAnimation: $0.useFillAnimation
                )
            } else {
                return nil
            }
        }
        let mappedMode: CameraScreenImpl.Mode
        switch mode {
        case .sticker:
            mappedMode = .sticker
        case .avatar:
            mappedMode = .avatar
        case .story:
            mappedMode = .story
        }
        let controller = CameraScreenImpl(
            context: context,
            mode: mappedMode,
            holder: cameraHolder as? CameraHolder,
            transitionIn: mappedTransitionIn,
            transitionOut: { value in
                return transitionOut(value).flatMap {
                    if let destinationView = $0.destinationView {
                        return CameraScreenImpl.TransitionOut(
                            destinationView: destinationView,
                            destinationRect: $0.destinationRect,
                            destinationCornerRadius: $0.destinationCornerRadius,
                            completion: $0.completion
                        )
                    } else {
                        return nil
                    }
                }
            },
            completion: { result, _, _, commit in
                completion(result, commit)
            }
        )
        if let transitionedOut {
            controller.transitionedOut = transitionedOut
        }
        return controller
    }
    
    public func makeChatMediaGalleryController(context: AccountContext, parameters: ChatMediaGalleryParameters) -> ViewController? {
        return makeChatMediaEditorGalleryController(context: context, parameters: parameters)
    }
    
    public func makeWallpaperMediaEditor(context: AccountContext, asset: PHAsset, screenImage: UIImage, cropRect: CGRect, previousState: Any?, referenceView: UIView, apply: @escaping (UIImage?, Any?) -> Void, fullSizeApply: @escaping (UIImage?) -> Void, beginTransitionOut: @escaping (Bool) -> Void, finishTransitionOut: @escaping () -> Void) -> ViewController {
        return WallpaperMediaEditorScreen(context: context, asset: asset, screenImage: screenImage, cropRect: cropRect, previousState: previousState, referenceView: referenceView, apply: apply, fullSizeApply: fullSizeApply, beginTransitionOut: beginTransitionOut, finishTransitionOut: finishTransitionOut)
    }
    
    public func makeMediaPickerScreen(context: AccountContext, hasSearch: Bool, completion: @escaping (Any) -> Void) -> ViewController {
        return mediaPickerController(context: context, hasSearch: hasSearch, completion: completion)
    }
    
    public func makeQrCodePhotoPickerScreen(context: AccountContext, completion: @escaping (PHAsset) -> Void) -> ViewController {
        return qrCodeMediaPickerController(context: context, completion: completion)
    }
    
    public func makePassportAttachmentFlow(context: AccountContext, intent: PassportCaptureIntent, present: @escaping (ViewController) -> Void, completion: @escaping ([TelegramMediaResource]) -> Void) {
        presentPassportAttachmentFlow(context: context, intent: intent, present: present, completion: completion)
    }
    
    public func makeStoryMediaPickerScreen(context: AccountContext, isDark: Bool, forCollage: Bool, selectionLimit: Int?, getSourceRect: @escaping () -> CGRect, completion: @escaping (Any, UIView, CGRect, UIImage?, @escaping (Bool?) -> (UIView, CGRect)?, @escaping () -> Void) -> Void, multipleCompletion: @escaping ([Any], Bool) -> Void, dismissed: @escaping () -> Void, groupsPresented: @escaping () -> Void) -> ViewController {
        return storyMediaPickerController(context: context, isDark: isDark, forCollage: forCollage, selectionLimit: selectionLimit, getSourceRect: getSourceRect, completion: completion, multipleCompletion: multipleCompletion, dismissed: dismissed, groupsPresented: groupsPresented)
    }
    
    public func makeStickerMediaPickerScreen(context: AccountContext, getSourceRect: @escaping () -> CGRect?, completion: @escaping (Any?, UIView?, CGRect, UIImage?, Bool, @escaping (Bool?) -> (UIView, CGRect)?, @escaping () -> Void) -> Void, dismissed: @escaping () -> Void) -> ViewController {
        return stickerMediaPickerController(context: context, getSourceRect: getSourceRect, completion: completion, dismissed: dismissed)
    }
    
    public func makeEmojiClearGroupContextController(presentationData: PresentationData, title: String, sourceView: UIView, sourceRect: CGRect, action: @escaping () -> Void) -> ViewController {
        return emojiClearGroupContextController(presentationData: presentationData, title: title, sourceView: sourceView, sourceRect: sourceRect, action: action)
    }
    
    public func makeAvatarMediaPickerScreen(context: AccountContext, peerType: PeerType, getSourceRect: @escaping () -> CGRect?, canDelete: Bool, performDelete: @escaping () -> Void, completion: @escaping (Any?, UIView?, CGRect, UIImage?, Bool, @escaping (Bool?) -> (UIView, CGRect)?, @escaping () -> Void) -> Void, dismissed: @escaping () -> Void) -> (ViewController?, Any?) {
        return avatarMediaPickerController(context: context, peerType: peerType, getSourceRect: getSourceRect, canDelete: canDelete, performDelete: performDelete, completion: completion, dismissed: dismissed)
    }

    public func makeStickerPickerScreen(context: AccountContext, inputData: Promise<StickerPickerInput>, completion: @escaping (FileMediaReference) -> Void) -> ViewController {
        let controller = StickerPickerScreen(context: context, inputData: inputData.get(), expanded: true, hasGifs: false, hasInteractiveStickers: false)
        controller.completion = { content in
            if let content, case let .file(file, _) = content {
                completion(file)
            }
            return true
        }
        return controller
    }
        
    public func makeProxySettingsController(sharedContext: SharedAccountContext, account: UnauthorizedAccount) -> ViewController {
        return proxySettingsController(accountManager: sharedContext.accountManager, sharedContext: sharedContext, network: account.network, mode: .modal, presentationData: sharedContext.currentPresentationData.with { $0 }, updatedPresentationData: sharedContext.presentationData)
    }
    
    public func makeDataAndStorageController(context: AccountContext, sensitiveContent: Bool) -> ViewController {
        return dataAndStorageController(context: context, focusOnItemTag: sensitiveContent ? DataAndStorageEntryTag.sensitiveContent : nil)
    }
    
    public func makeInstalledStickerPacksController(context: AccountContext, mode: InstalledStickerPacksControllerMode, forceTheme: PresentationTheme?) -> ViewController {
        return installedStickerPacksController(context: context, mode: mode, forceTheme: forceTheme)
    }
    
    public func makeChannelStatsController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peerId: EnginePeer.Id, boosts: Bool, boostStatus: ChannelBoostStatus?) -> ViewController {
        return channelStatsController(context: context, updatedPresentationData: updatedPresentationData, peerId: peerId, section: boosts ? .boosts : .stats, boostStatus: boostStatus)
    }
    
    public func makeMessagesStatsController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, messageId: EngineMessage.Id) -> ViewController {
        return messageStatsController(context: context, updatedPresentationData: updatedPresentationData, subject: .message(id: messageId))
    }
    
    public func makePollStatsScreen(context: AccountContext, messageId: EngineMessage.Id) -> ViewController {
        return PollStatsScreen(context: context, messageId: messageId)
    }
    public func makeStoryStatsController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peerId: EnginePeer.Id, storyId: Int32, storyItem: EngineStoryItem, fromStory: Bool) -> ViewController {
        return messageStatsController(context: context, updatedPresentationData: updatedPresentationData, subject: .story(peerId: peerId, id: storyId, item: storyItem, fromStory: fromStory))
    }
    
    public func makeStarsTransactionsScreen(context: AccountContext, starsContext: StarsContext) -> ViewController {
        return StarsTransactionsScreen(context: context, starsContext: starsContext)
    }
        
    public func makeStarsPurchaseScreen(context: AccountContext, starsContext: StarsContext, options: [Any], purpose: StarsPurchasePurpose, targetPeerId: EnginePeer.Id?, customTheme: PresentationTheme?, completion: @escaping (Int64) -> Void) -> ViewController {
        return StarsPurchaseScreen(context: context, starsContext: starsContext, options: options, purpose: purpose, targetPeerId: targetPeerId, customTheme: customTheme, completion: completion)
    }
        
    public func makeStarsTransferScreen(context: AccountContext, starsContext: StarsContext, invoice: TelegramMediaInvoice, source: BotPaymentInvoiceSource, extendedMedia: [TelegramExtendedMedia], inputData: Signal<(StarsContext.State, BotPaymentForm, EnginePeer?, EnginePeer?)?, NoError>, completion: @escaping (Bool) -> Void) -> ViewController {
        return StarsTransferScreen(context: context, starsContext: starsContext, invoice: invoice, source: source, extendedMedia: extendedMedia, inputData: inputData, navigateToPeer: { [weak self] peer in
            guard let self else {
                return
            }
            Task { @MainActor [weak self] in
                self?.pushPeerInfoController(context: context, peer: peer, avatarInitiallyExpanded: peer.smallProfileImage != nil, push: { infoController in
                    if let navigationController = self?.mainWindow?.viewController as? NavigationController {
                        navigationController.pushViewController(infoController)
                    }
                })
            }
        }, completion: completion)
    }
    
    public func makeStarsSubscriptionTransferScreen(context: AccountContext, starsContext: StarsContext, invoice: TelegramMediaInvoice, link: String, inputData: Signal<(StarsContext.State, BotPaymentForm, EnginePeer?, EnginePeer?)?, NoError>, navigateToPeer: @escaping (EnginePeer) -> Void) -> ViewController {
        return StarsTransferScreen(context: context, starsContext: starsContext, invoice: invoice, source: .starsChatSubscription(hash: link), extendedMedia: [], inputData: inputData, navigateToPeer: navigateToPeer, completion: { _ in })
    }
    
    public func makeStarsTransactionScreen(context: AccountContext, transaction: StarsContext.State.Transaction, peer: EnginePeer) -> ViewController {
        return StarsTransactionScreen(context: context, subject: .transaction(transaction, peer))
    }
    
    public func makeStarsReceiptScreen(context: AccountContext, receipt: BotPaymentReceipt) -> ViewController {
        return StarsTransactionScreen(context: context, subject: .receipt(receipt))
    }
    
    public func makeStarsSubscriptionScreen(context: AccountContext, subscription: StarsContext.State.Subscription, update: @escaping (Bool) -> Void) -> ViewController {
        return StarsTransactionScreen(context: context, subject: .subscription(subscription), updateSubscription: update)
    }
    
    public func makeStarsSubscriptionScreen(context: AccountContext, peer: EnginePeer, pricing: StarsSubscriptionPricing, importer: PeerInvitationImportersState.Importer, usdRate: Double) -> ViewController {
        return StarsTransactionScreen(context: context, subject: .importer(peer, pricing, importer, usdRate))
    }
    
    public func makeStarsStatisticsScreen(context: AccountContext, peerId: EnginePeer.Id, revenueContext: StarsRevenueStatsContext) -> ViewController {
        return StarsStatisticsScreen(context: context, peerId: peerId, revenueContext: revenueContext)
    }
    
    public func makeStarsAmountScreen(context: AccountContext, initialValue: Int64?, completion: @escaping (Int64) -> Void) -> ViewController {
        return StarsWithdrawScreen(context: context, mode: .paidMedia(initialValue, completion: completion))
    }
    
    public func makeStarsWithdrawalScreen(context: AccountContext, stats: StarsRevenueStats, completion: @escaping (Int64) -> Void) -> ViewController {
        return StarsWithdrawScreen(context: context, mode: .withdraw(stats, completion: completion))
    }
    
    public func makeStarsWithdrawalScreen(context: AccountContext, subject: StarsWithdrawalScreenSubject) -> ViewController {
        let mode: StarsWithdrawScreen.Mode
        switch subject {
        case let .withdraw(completion):
            mode = .accountWithdraw(completion: completion)
        case let .enterAmount(current, minValue, fractionAfterCommission, kind, completion):
            mode = .paidMessages(current: current.value, minValue: minValue.value, fractionAfterCommission: fractionAfterCommission, kind: kind, completion: completion)
        case let .postSuggestion(channel, isFromAdmin, current, timestamp, completion):
            mode = .suggestedPost(mode: .sender(channel: channel, isFromAdmin: isFromAdmin), price: current, timestamp: timestamp, completion: completion)
        case let .postSuggestionModification(current, timestamp, completion):
            mode = .suggestedPost(mode: .admin, price: current, timestamp: timestamp, completion: completion)
        case let .starGiftOffer(peer, gift, completion):
            mode = .starGiftOffer(peer: peer, gift: gift, completion: completion)
        case let .starGiftOnchainOffer(gift, completion):
            mode = .starGiftOnchainOffer(gift: gift, completion: completion)
        }
        return StarsWithdrawScreen(context: context, mode: mode)
    }
    
    public func makeStarGiftResellScreen(context: AccountContext, gift: StarGift.UniqueGift, update: Bool, completion: @escaping (CurrencyAmount) -> Void) -> ViewController {
        return StarsWithdrawScreen(context: context, mode: .starGiftResell(gift, update, completion: completion))
    }
    
    public func makeStarsGiftScreen(context: AccountContext, message: EngineMessage) -> ViewController {
        return StarsTransactionScreen(context: context, subject: .gift(message))
    }
    
    public func makeStarsGiveawayBoostScreen(context: AccountContext, peerId: EnginePeer.Id, boost: ChannelBoostersContext.State.Boost) -> ViewController {
        return StarsTransactionScreen(context: context, subject: .boost(peerId, boost))
    }
    
    public func makeStarsIntroScreen(context: AccountContext) -> ViewController {
        return StarsIntroScreen(context: context)
    }

    public func makeWalletScreen(context: AccountContext, subject: WalletScreenSubject) -> ViewController {
        guard let walletContext = context.walletContext else {
            fatalError()
        }

        return WalletScreen(
            context: context,
            walletContext: walletContext,
            subject: subject
        )
    }

    public func makeWalletReceiveScreen(context: AccountContext, address: String) -> ViewController {
        return WalletReceiveScreen(context: context, address: address)
    }

    public func makeWalletReceiveScreen(context: AccountContext, address: String, isOwnWallet: Bool) -> ViewController {
        return WalletReceiveScreen(context: context, address: address, isOwnWallet: isOwnWallet)
    }

    public func makeWalletReceiveScreen(context: AccountContext, address: String, appeared: @escaping () -> Void) -> ViewController {
        return WalletReceiveScreen(context: context, address: address, appeared: appeared)
    }

    public func makeWalletImportScreen(context: AccountContext, mode: WalletImportScreenMode, completion: (() -> Void)?) -> ViewController {
        guard let walletContext = context.walletContext else {
            preconditionFailure("Wallet is only available in the main account context")
        }
        return WalletImportScreen(context: context, walletContext: walletContext, mode: mode, completion: completion)
    }

    public func makeWalletSettingsScreen(context: AccountContext) -> ViewController {
        guard let walletContext = context.walletContext else {
            preconditionFailure("Wallet is only available in the main account context")
        }
        return WalletSettingsScreen(context: context, walletContext: walletContext)
    }

    public func makeWalletAppsScreen(context: AccountContext) -> ViewController {
        guard let walletContext = context.walletContext else {
            preconditionFailure("Wallet is only available in the main account context")
        }
        return WalletAppsScreen(context: context, walletContext: walletContext)
    }

    public func makeWalletWordsScreen(context: AccountContext, words: [String], verify: Bool, dismissOnBackgroundOrLock: Bool = false, completion: (() -> Void)?) -> ViewController {
        return WalletWordsScreen(context: context, words: words, verify: verify, dismissOnBackgroundOrLock: dismissOnBackgroundOrLock, completion: completion)
    }

    public func makeWalletWordsScreen(context: AccountContext, words: [String], mode: WalletWordsScreenMode, completion: (() -> Void)?) -> ViewController {
        return WalletWordsScreen(context: context, words: words, mode: mode, completion: completion)
    }
    
    public func makeWalletInfoScreen(context: AccountContext, mode: WalletInfoScreenMode, completion: (() -> Void)?) -> ViewController {
        return WalletInfoScreen(context: context, mode: mode, completion: completion)
    }

    public func makeWalletInfoScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>), mode: WalletInfoScreenMode, completion: (() -> Void)?) -> ViewController {
        return WalletInfoScreen(context: context, updatedPresentationData: updatedPresentationData, mode: mode, completion: completion)
    }

    public func makeWalletConnectScreen(context: AccountContext, walletContext: WalletContext, request: WalletContext.TonConnectRequest, cancelled: @escaping () -> Void, connect: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void) -> ViewController {
        return WalletConnectScreen(context: context, walletContext: walletContext, request: request, cancelled: cancelled, connect: connect)
    }

    public func makeWalletTransferScreen(context: AccountContext, walletContext: WalletContext, request: WalletContext.TonConnectOperationRequest, requester: EnginePeer?, ignoresTouchesFor: Double, cancelled: @escaping () -> Void, confirm: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void) -> ViewController {
        return WalletTransferScreen(context: context, walletContext: walletContext, request: request, requester: requester, ignoresTouchesFor: ignoresTouchesFor, cancelled: cancelled, confirm: confirm)
    }

    public func makeWalletTransactionScreen(context: AccountContext, transaction: WalletContext.Transaction, fromChat: Bool, decryptCommentOnOpen: Bool) -> ViewController {
        return WalletTransactionScreen(context: context, transaction: transaction, fromChat: fromChat, decryptCommentOnOpen: decryptCommentOnOpen)
    }

    public func makeWalletTransactionScreen(context: AccountContext, walletContext: WalletContext, transaction: WalletContext.Transaction, fromChat: Bool, decryptCommentOnOpen: Bool) -> ViewController {
        return WalletTransactionScreen(context: context, walletContext: walletContext, transaction: transaction, fromChat: fromChat, decryptCommentOnOpen: decryptCommentOnOpen)
    }

    public func makeWalletTransactionScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>), walletContext: WalletContext, transaction: WalletContext.Transaction, fromChat: Bool, decryptCommentOnOpen: Bool) -> ViewController {
        return WalletTransactionScreen(context: context, updatedPresentationData: updatedPresentationData, walletContext: walletContext, transaction: transaction, fromChat: fromChat, decryptCommentOnOpen: decryptCommentOnOpen)
    }

    public func makeWalletTransactionPreviewScreen(context: AccountContext, walletContext: WalletContext, preparedTransfer: WalletContext.PreparedTransfer, dismissSendScreen: @escaping () -> Void) -> ViewController {
        return WalletTransactionPreviewScreen(
            context: context,
            walletContext: walletContext,
            preparedTransfer: preparedTransfer,
            dismissSendScreen: dismissSendScreen
        )
    }

    public func makeWalletTransactionPreviewScreen(context: AccountContext, walletContext: WalletContext, address: String, amount: Int64, sendAll: Bool, comment: String?, initialFee: Int64?, dismissSendScreen: @escaping () -> Void) -> ViewController {
        return WalletTransactionPreviewScreen(
            context: context,
            walletContext: walletContext,
            address: address,
            amount: amount,
            sendAll: sendAll,
            comment: comment,
            initialFee: initialFee,
            dismissSendScreen: dismissSendScreen
        )
    }

    public func makeWalletTransactionPreviewScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>), walletContext: WalletContext, address: String, amount: Int64, sendAll: Bool, comment: String?, initialFee: Int64?, dismissSendScreen: @escaping () -> Void) -> ViewController {
        return WalletTransactionPreviewScreen(
            context: context,
            updatedPresentationData: updatedPresentationData,
            walletContext: walletContext,
            address: address,
            amount: amount,
            sendAll: sendAll,
            comment: comment,
            initialFee: initialFee,
            dismissSendScreen: dismissSendScreen
        )
    }

    public func makeWalletTransactionPreviewScreen(context: AccountContext, walletContext: WalletContext, address: String, recipientPeer: EnginePeer?, collectible: WalletContext.Collectible, comment: String?, dismissSendScreen: @escaping () -> Void) -> ViewController {
        return WalletTransactionPreviewScreen(
            context: context,
            walletContext: walletContext,
            address: address,
            recipientPeer: recipientPeer,
            amount: 0,
            sendAll: false,
            comment: comment,
            collectible: collectible,
            dismissSendScreen: dismissSendScreen
        )
    }

    public func makeWalletCollectibleScreen(context: AccountContext, walletContext: WalletContext, collectible: WalletContext.Collectible, stickerHost: WalletCollectibleStickerHost?, collectibleSent: @escaping (String) -> Void, giftUpdated: @escaping (StarGift.UniqueGift) -> Void, openTransfer: Bool) -> ViewController {
        return WalletCollectibleScreen(
            context: context,
            walletContext: walletContext,
            collectible: collectible,
            stickerHost: stickerHost,
            collectibleSent: collectibleSent,
            giftUpdated: giftUpdated,
            openTransferOnAppear: openTransfer,
            moveToGifts: { collectible, controller, completion in
                guard let slug = collectible.giftSlug else {
                    return
                }
                presentGiftMoveFromWalletToProfile(context: context, slug: slug, controller: controller, completion: completion)
            }
        )
    }

    public func authorizeWalletAccess(context: AccountContext, completion: @escaping (Bool) -> Void) {
        let _ = passcodeEntryController(context: context, completion: completion).start(next: { [weak self] controller in
            guard let self, let controller else {
                return
            }
            self.mainWindow?.present(controller, on: .root)
        })
    }

    public func makeGiftViewScreen(context: AccountContext, message: EngineMessage, shareStory: ((StarGift.UniqueGift) -> Void)?) -> ViewController {
        return GiftViewScreen(context: context, subject: .message(message), shareStory: shareStory)
    }
    
    public func makeGiftViewScreen(context: AccountContext, gift: StarGift.UniqueGift, shareStory: ((StarGift.UniqueGift) -> Void)?, openChatTheme: (() -> Void)?, dismissed: (() -> Void)?) -> ViewController {
        let controller = GiftViewScreen(context: context, subject: .uniqueGift(gift, nil), shareStory: shareStory, openChatTheme: openChatTheme)
        controller.disposed = {
            dismissed?()
        }
        return controller
    }
    
    public func makeGiftViewScreen(context: AccountContext, profileGift: ProfileGiftsContext.State.StarGift, profileGiftsContext: ProfileGiftsContext?, dismissed: (() -> Void)?) -> ViewController {
        let controller = GiftViewScreen(context: context, subject: .profileGift(context.account.peerId, profileGift), profileGiftsContext: profileGiftsContext)
        controller.disposed = {
            dismissed?()
        }
        return controller
    }
    
    public func makeGiftWearPreviewScreen(context: AccountContext, gift: StarGift, attributes: [StarGift.UniqueGift.Attribute]?) -> ViewController {
        return GiftViewScreen(context: context, subject: .wearPreview(gift, attributes))
    }
    
    public func makeGiftUpgradePreviewScreen(context: AccountContext, gift: StarGift.Gift, attributes: [StarGift.UniqueGift.Attribute], peerName: String) -> ViewController {
        return GiftViewScreen(context: context, subject: .upgradePreview(gift, attributes, peerName))
    }
    
    public func makeGiftAuctionInfoScreen(context: AccountContext, auctionContext: GiftAuctionContext, completion: (() -> Void)?) -> ViewController {
        return GiftAuctionInfoScreen(context: context, auctionContext: auctionContext, completion: completion)
    }
    
    public func makeGiftAuctionBidScreen(context: AccountContext, toPeerId: EnginePeer.Id, text: String?, entities: [MessageTextEntity]?, hideName: Bool, auctionContext: GiftAuctionContext, acquiredGifts: Signal<[GiftAuctionAcquiredGift], NoError>?) -> ViewController {
        return GiftAuctionBidScreen(context: context, toPeerId: toPeerId, text: text, entities: entities, hideName: hideName, auctionContext: auctionContext, acquiredGifts: acquiredGifts)
    }
    
    public func makeGiftAuctionViewScreen(context: AccountContext, auctionContext: GiftAuctionContext, peerId: EnginePeer.Id?, completion: @escaping (Signal<[GiftAuctionAcquiredGift], NoError>, [StarGift.UniqueGift.Attribute]?) -> Void) -> ViewController {
        return GiftAuctionViewScreen(context: context, auctionContext: auctionContext, peerId: peerId, completion: completion)
    }
    
    public func makeGiftAuctionActiveBidsScreen(context: AccountContext) -> ViewController {
        return GiftAuctionActiveBidsScreen(context: context)
    }
    
    public func makeGiftOfferScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, gift: StarGift.UniqueGift, peer: EnginePeer, amount: CurrencyAmount, commit: @escaping () -> Void) -> ViewController {
        return giftOfferAlertController(context: context, updatedPresentationData: updatedPresentationData, gift: gift, peer: peer, amount: amount, commit: commit)
    }
    
    public func makeGiftUpgradeVariantsScreen(context: AccountContext, gift: StarGift, crafted: Bool, attributes: [StarGift.UniqueGift.Attribute], selectedAttributes: [StarGift.UniqueGift.Attribute]?, focusedAttribute: StarGift.UniqueGift.Attribute?) -> ViewController {
        return GiftUpgradeVariantsScreen(context: context, gift: gift, crafted: crafted, attributes: attributes, selectedAttributes: selectedAttributes, focusedAttribute: focusedAttribute)
    }
    
    public func makeGiftAuctionWearPreviewScreen(context: AccountContext, auctionContext: GiftAuctionContext, acquiredGifts: Signal<[GiftAuctionAcquiredGift], NoError>?, attributes: [StarGift.UniqueGift.Attribute], completion: @escaping () -> Void) -> ViewController {
        return GiftAuctionWearPreviewScreen(context: context, auctionContext: auctionContext, attributes: attributes, completion: completion)
    }
    
    public func makeGiftCraftScreen(context: AccountContext, gift: StarGift.UniqueGift, profileGiftsContext: ProfileGiftsContext?) -> ViewController {
        return GiftCraftScreen(context: context, gift: gift, profileGiftsContext: profileGiftsContext)
    }
    
    public func makeGiftDemoScreen(context: AccountContext) -> ViewController {
        return GiftDemoScreen(context: context)
    }
    
    public func makeStorySharingScreen(context: AccountContext, subject: StorySharingSubject, parentController: ViewController) -> ViewController {
        let editorSubject: Signal<MediaEditorScreenImpl.Subject?, NoError>
        switch subject {
        case let .messages(messages):
            editorSubject = .single(.message(messages.map { $0.id }))
        case let .gift(gift):
            editorSubject = .single(.gift(gift))
        }
        
        let externalState = MediaEditorTransitionOutExternalState(
            storyTarget: nil,
            isForcedTarget: false,
            isPeerArchived: false,
            transitionOut: nil
        )
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        let controller = MediaEditorScreenImpl(
            context: context,
            mode: .storyEditor(remainingCount: 1),
            subject: editorSubject,
            transitionIn: nil,
            transitionOut: { _, _ in
                return nil
            },
            completion: { [weak parentController] results, commit in
                guard let result = results.first else {
                    return
                }
                let targetPeerId: EnginePeer.Id
                let target: Stories.PendingTarget
                if let sendAsPeerId = result.options.sendAsPeerId {
                    target = .peer(sendAsPeerId)
                    targetPeerId = sendAsPeerId
                } else {
                    target = .myStories
                    targetPeerId = context.account.peerId
                }
                externalState.storyTarget = target
                
                if let rootController = context.sharedContext.mainWindow?.viewController as? TelegramRootControllerInterface {
                    rootController.proceedWithStoryUpload(target: target, results: [result], existingMedia: nil, forwardInfo: nil, externalState: externalState, commit: commit)
                }
                
                let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: targetPeerId))
                |> deliverOnMainQueue).start(next: { peer in
                    guard let peer else {
                        return
                    }
                    let text: String
                    if case .channel = peer {
                        text = presentationData.strings.Story_MessageReposted_Channel(peer.compactDisplayTitle).string
                    } else {
                        text = presentationData.strings.Story_MessageReposted_Personal
                    }
                    Queue.mainQueue().after(0.25) {
                        parentController?.present(UndoOverlayController(
                            presentationData: presentationData,
                            content: .forward(savedMessages: false, text: text),
                            elevatedLayout: false,
                            action: { _ in return false }
                        ), in: .current)
                        
                        Queue.mainQueue().after(0.1) {
                            HapticFeedback().success()
                        }
                    }
                })
            }
        )
        return controller
    }
    
    public func makeContentReportScreen(context: AccountContext, subject: ReportContentSubject, forceDark: Bool, present: @escaping (ViewController) -> Void, completion: @escaping () -> Void, requestSelectMessages: ((String, Data, String?) -> Void)?) {
        let _ = (context.engine.messages.reportContent(subject: subject, option: nil, message: nil)
        |> deliverOnMainQueue).startStandalone(next: { result in
            if case let .options(title, options) = result {
                present(ContentReportScreen(context: context, subject: subject, title: title, options: options, forceDark: forceDark, completed: completion, requestSelectMessages: requestSelectMessages))
            }
        })
    }
    
    public func makeShareScreen(context: AccountContext, params: ShareControllerParams) -> ViewController {
        func mapSubject(_ subject: ShareControllerSubject) -> (ShareScreenSubject, ShareControllerSubject.MediaParameters?) {
            switch subject {
            case let .url(url): return (.url(url), nil)
            case let .text(text): return (.text(text), nil)
            case let .quote(text, url): return (.quote(text: text, url: url), nil)
            case let .messages(messages): return (.messages(messages), nil)
            case let .image(representations): return (.image(representations), nil)
            case let .media(reference, parameters): return (.media(reference), parameters)
            case let .mapMedia(media): return (.mapMedia(media), nil)
            case let .fromExternal(count, send): return (.fromExternal(count, send), nil)
            }
        }
        let (subject, mediaParameters) = mapSubject(params.subject)
        let segmentedValues = params.segmentedValues?.map { value in
            ShareScreenSegmentedValue(title: value.title, subject: mapSubject(value.subject).0, actionTitle: value.actionTitle)
        }
        let screen = ShareScreen(
            context: context,
            subject: subject,
            externalShare: params.externalShare,
            presetText: params.presetText,
            shareStory: params.shareStory,
            preferredAction: params.preferredAction,
            externalShareSubject: segmentedValues == nil ? params.subject : nil,
            shareAsLink: params.shareAsLink,
            forceTheme: params.forceTheme,
            updatedPresentationData: params.updatedPresentationData,
            mediaParameters: mediaParameters,
            segmentedValues: segmentedValues,
            collectibleItemInfo: params.collectibleItemInfo,
            forcedActionTitle: params.forcedActionTitle,
            showInChat: params.showInChat,
            immediatePeerId: params.immediatePeerId
        )
        var shared = false
        if let linkCopied = params.onMediaTimestampLinkCopied {
            screen.linkCopied = linkCopied
        }
        screen.canSendInHighQuality = params.canSendInHighQuality
        screen.actionCompleted = params.actionCompleted
        screen.externalShareStarted = params.externalShareStarted
        screen.sent = { ids in
            shared = true
            params.completed?(ids)
        }
        screen.enqueued = { ids, correlationIds in
            params.enqueued?(ids, correlationIds)
        }
        screen.dismissed = { params.dismissed?(shared) }
        let theme = params.forceTheme ?? params.updatedPresentationData?.initial.theme ?? self.currentPresentationData.with { $0 }.theme
        return ShareScreenHostController(screen: screen, theme: theme)
    }

    public func presentExternalShare(context: AccountContext, subject: ShareControllerSubject, shareAsLink: Bool) {
        ShareController.presentExternalShare(context: context, subject: subject, shareAsLink: shareAsLink)
    }
    
    public func makeMiniAppListScreenInitialData(context: AccountContext) -> Signal<MiniAppListScreenInitialData, NoError> {
        return MiniAppListScreen.initialData(context: context)
    }
    
    public func makeMiniAppListScreen(context: AccountContext, initialData: MiniAppListScreenInitialData) -> ViewController {
        return MiniAppListScreen(context: context, initialData: initialData as! MiniAppListScreen.InitialData)
    }
    
    public func makeIncomingMessagePrivacyScreen(context: AccountContext, value: GlobalPrivacySettings.NonContactChatsPrivacy, exceptions: SelectivePrivacySettings, update: @escaping (GlobalPrivacySettings.NonContactChatsPrivacy) -> Void) -> ViewController {
        return incomingMessagePrivacyScreen(context: context, value: value, exceptions: exceptions, update: update)
    }

    public func openBotApp(context: AccountContext, parentController: ViewController, botApp: BotApp?, botPeer: EnginePeer, payload: String?, mode: ResolvedStartAppMode, isOnramp: Bool, willOpen: @escaping () -> Void, completion: @escaping () -> Void) {
        ChatControllerImpl.presentBotApp(
            context: context,
            parentController: parentController,
            botApp: botApp,
            botPeer: botPeer,
            payload: payload,
            mode: mode,
            isOnramp: isOnramp,
            willOpen: willOpen,
            opened: completion
        )
    }
    
    public func openWebApp(context: AccountContext, parentController: ViewController, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, botPeer: EnginePeer, chatPeer: EnginePeer?, threadId: Int64?, buttonText: String, url: String, simple: Bool, source: ChatOpenWebViewSource, skipTermsOfService: Bool, payload: String?, verifyAgeCompletion: ((Int) -> Void)?) {
        openWebAppImpl(context: context, parentController: parentController, updatedPresentationData: updatedPresentationData, botPeer: botPeer, chatPeer: chatPeer, threadId: threadId, buttonText: buttonText, url: url, simple: simple, source: source, skipTermsOfService: skipTermsOfService, payload: payload, verifyAgeCompletion: verifyAgeCompletion)
    }
    
    public func openJoinChatWebView(context: AccountContext, parentController: ViewController, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, webView: JoinChatWebView, chatTitle: String) {
        openJoinChatWebViewImpl(context: context, parentController: parentController, updatedPresentationData: updatedPresentationData, webView: webView, chatTitle: chatTitle)
    }

    public func makeAffiliateProgramSetupScreenInitialData(context: AccountContext, peerId: EnginePeer.Id, mode: AffiliateProgramSetupScreenMode) -> Signal<AffiliateProgramSetupScreenInitialData, NoError> {
        return AffiliateProgramSetupScreen.content(context: context, peerId: peerId, mode: mode)
    }
    
    public func makeAffiliateProgramSetupScreen(context: AccountContext, initialData: AffiliateProgramSetupScreenInitialData) -> ViewController {
        return AffiliateProgramSetupScreen(context: context, initialContent: initialData)
    }
    
    public func makeAffiliateProgramJoinScreen(context: AccountContext, sourcePeer: EnginePeer, commissionPermille: Int32, programDuration: Int32?, revenuePerUser: Double, mode: JoinAffiliateProgramScreenMode) -> ViewController {
        return JoinAffiliateProgramScreen(context: context, sourcePeer: sourcePeer, commissionPermille: commissionPermille, programDuration: programDuration, revenuePerUser: revenuePerUser, mode: mode)
    }
    
    public func makeJoinSubjectScreen(context: AccountContext, mode: JoinSubjectScreenMode) -> ViewController {
        return JoinSubjectScreen(context: context, mode: mode)
    }
    
    public func makeOldChannelsController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, intent: OldChannelsControllerIntent, completed: @escaping (Bool) -> Void) -> ViewController {
        return oldChannelsController(context: context, updatedPresentationData: updatedPresentationData, intent: intent, completed: completed)
    }
    
    public func makeGalleryController(context: AccountContext, source: GalleryControllerItemSource, streamSingleVideo: Bool, isPreview: Bool) -> ViewController {
        let controller = GalleryController(context: context, source: source, streamSingleVideo: streamSingleVideo, replaceRootController: { _, _ in
        }, baseNavigationController: nil)
        if isPreview {
            controller.setHintWillBePresentedInPreviewingContext(true)
        }
        return controller
    }
    
    public func makeAccountFreezeInfoScreen(context: AccountContext) -> ViewController {
        return AccountFreezeInfoScreen(context: context)
    }

    public func makeSendInviteLinkScreen(context: AccountContext, subject: SendInviteLinkScreenSubject, peers: [TelegramForbiddenInvitePeer], theme: PresentationTheme?) -> ViewController {
        return SendInviteLinkScreen(context: context, subject: subject, peers: peers, theme: theme)
    }

    public func makeCommunitiesScreen(context: AccountContext, peerId: EnginePeer.Id?) -> ViewController {
        return CommunitiesScreen(context: context, peerId: peerId)
    }

    public func makeCommunityAddScreen(context: AccountContext, communityId: EnginePeer.Id, peerId: EnginePeer.Id, completed: @escaping (Bool) -> Void) -> ViewController {
        return CommunityAddScreen(context: context, communityId: communityId, peerId: peerId, completed: completed)
    }

    public func makeCommunityAddScreen(context: AccountContext, communityId: EnginePeer.Id, peerId: EnginePeer.Id, requiresConfirmation: Bool, completed: @escaping (Bool) -> Void) -> ViewController {
        return CommunityAddScreen(context: context, communityId: communityId, peerId: peerId, requiresConfirmation: requiresConfirmation, completed: completed)
    }

    public func makeCommunityAddScreen(context: AccountContext, peerId: EnginePeer.Id, initialVisibility: Bool, completed: @escaping (Bool) -> Void) -> ViewController {
        return CommunityAddScreen(context: context, peerId: peerId, initialVisibility: initialVisibility, draftCompleted: completed)
    }

    public func makeCommunityEditScreen(context: AccountContext, communityId: EnginePeer.Id) -> ViewController {
        return CommunityEditScreen(context: context, communityId: communityId)
    }

    public func makeCommunityEditScreen(context: AccountContext, mode: CommunityEditScreenMode, completed: @escaping () -> Void) -> ViewController {
        return CommunityEditScreen(context: context, mode: mode, completed: completed)
    }

    public func makeCommunityRequestsScreen(context: AccountContext, communityId: EnginePeer.Id, existingContext: CommunityPeerLinkRequestsContext?) -> ViewController {
        return CommunityRequestsScreen(context: context, communityId: communityId, existingContext: existingContext)
    }

    public func makeCommunityViewScreen(context: AccountContext, communityId: EnginePeer.Id, mode: CommunityViewScreenMode) -> ViewController {
        return CommunityViewScreenImpl(context: context, communityId: communityId, mode: mode)
    }

    public func makeCommunityPeerSelectionScreen(context: AccountContext, communityId: EnginePeer.Id, selectionOptions: CommunityPeerSelectionOptions) -> ViewController {
        return CommunityViewScreenImpl(context: context, communityId: communityId, mode: .fullscreen, selectionOptions: selectionOptions)
    }

    public func makeCocoonInfoScreen(context: AccountContext) -> ViewController {
        return CocoonInfoScreen(context: context)
    }
    
    public func makeLinkEditController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, text: String, link: String?, apply: @escaping (String?, TelegramMediaWebpage?) -> Void) -> ViewController {
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        return chatTextLinkEditController(context: context, updatedPresentationData: updatedPresentationData, text: presentationData.strings.TextFormat_AddLinkText(text).string, link: link, apply: apply)
    }
    
    @available(iOS 13.0, *)
    public func makePostSuggestionsSettingsScreen(context: AccountContext, peerId: EnginePeer.Id) async -> ViewController {
        return await PostSuggestionsSettingsScreen(context: context, peerId: peerId, completion: {})
    }
    
    public func makeForumSettingsScreen(context: AccountContext, peerId: EnginePeer.Id) -> ViewController {
        return ForumSettingsScreen(context: context, peerId: peerId)
    }
    
    public func makeBirthdayPickerScreen(context: AccountContext, settings: Promise<AccountPrivacySettings?>, openSettings: @escaping (() -> Void), completion: @escaping (TelegramBirthday) -> Void) -> ViewController {
        return BirthdayPickerScreen(
            context: context,
            mode: .generic,
            settings: settings.get(),
            openSettings: openSettings,
            completion: completion
        )
    }
    
    public func makeBirthdaySuggestionScreen(context: AccountContext, peerId: EnginePeer.Id, completion: @escaping (TelegramBirthday) -> Void) -> ViewController {
        return BirthdayPickerScreen(
            context: context,
            mode: .suggest(peerId),
            settings: .single(nil),
            openSettings: nil,
            completion: completion
        )
    }
    
    public func makeBirthdayAcceptSuggestionScreen(context: AccountContext, birthday: TelegramBirthday, settings: Promise<AccountPrivacySettings?>, openSettings: @escaping () -> Void, completion: @escaping (TelegramBirthday) -> Void) -> ViewController {
        return BirthdayPickerScreen(
            context: context,
            mode: .acceptSuggestion(birthday),
            settings: settings.get(),
            openSettings: openSettings,
            completion: completion
        )
    }
    
    public func makeChannelMembersSearchController(params: ChannelMembersSearchControllerParams) -> ChannelMembersSearchController {
        return ChannelMembersSearchControllerImpl(params: params)
    }
    
    public func makeNewContactScreen(context: AccountContext, peer: EnginePeer?, firstName: String?, lastName: String?, phoneNumber: String?, shareViaException: Bool, contactData: DeviceContactExtendedData?, completion: @escaping (EnginePeer?, DeviceContactStableId?, DeviceContactExtendedData?) -> Void) -> ViewController {
        return NewContactScreen(context: context, initialData: NewContactScreen.initialData(peer: peer, firstName: firstName, lastName: lastName, phoneNumber: phoneNumber, shareViaException: shareViaException, contactData: contactData), completion: completion)
    }
    
    public func makeLoginEmailSetupController(context: AccountContext, blocking: Bool, emailPattern: String?, canAutoDismissIfNeeded: Bool, navigationController: NavigationController?, completion: @escaping () -> Void, dismiss: @escaping () -> Void) -> ViewController {
        return loginEmailSetupController(context: context, blocking: blocking, emailPattern: emailPattern, canAutoDismissIfNeeded: canAutoDismissIfNeeded, navigationController: navigationController, completion: completion, dismiss: dismiss)
    }
    
    public func makePasskeySetupController(context: AccountContext, displaySkip: Bool, navigationController: NavigationController?, completion: @escaping () -> Void, dismiss: @escaping () -> Void) -> ViewController {
        return PasskeysScreen(context: context, displaySkip: displaySkip, initialPasskeysData: nil, passkeysDataUpdated: { _ in }, completion: completion, cancel: dismiss)
    }
    
    public func makeChatCustomRankSetupScreen(context: AccountContext, peerId: EnginePeer.Id, participantId: EnginePeer.Id, rank: String?, role: ChatRankInfoScreenRole) -> ViewController {
        return ChatParticipantRightsScreen(context: context, subject: .rank(peerId: peerId, participantId: participantId, rank: rank, role: role))
    }
    
    public func makePeerCopyProtectionInfoScreen(context: AccountContext, completion: @escaping () -> Void) -> ViewController {
        return PeerCopyProtectionInfoScreen(context: context, completion: completion)
    }
    
    public func makeChatRankInfoScreen(context: AccountContext, chatPeer: EnginePeer, userPeer: EnginePeer, role: ChatRankInfoScreenRole, rank: String, canChange: Bool, completion: @escaping () -> Void) -> ViewController {
        return ChatRankInfoScreen(context: context, chatPeer: chatPeer, userPeer: userPeer, role: role, rank: rank, canChange: canChange, completion: completion)
    }
    
    public func makeChatRankPreviewItem(context: AccountContext, peer: EnginePeer, rank: String, rankRole: ChatRankInfoScreenRole, theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder, sectionId: Int32) -> ListViewItem {
        let messageItem = RankChatPreviewItem.MessageItem(
            peer: peer,
            text: "Reinhardt, we need to find you some new tunes.",
            entities: nil,
            media: [],
            rank: rank,
            rankRole: rankRole
        )
        return RankChatPreviewItem(context: context, systemStyle: .glass, theme: theme, componentTheme: theme, strings: strings, sectionId: sectionId, fontSize: fontSize, chatBubbleCorners: chatBubbleCorners, wallpaper: wallpaper, dateTimeFormat: dateTimeFormat, nameDisplayOrder: nameOrder, messageItems: [messageItem])
    }
    
    public func makeTextProcessingScreen(
        context: AccountContext,
        theme: PresentationTheme?,
        mode: TextProcessingScreenMode,
        inputText: ComposedRichMessage,
        copyResult: ((ComposedRichMessage) -> Void)?,
        translateChat: ((String) -> Void)?
    ) async -> ViewController {
        return await TextProcessingScreen(
            context: context,
            theme: theme,
            mode: mode,
            inputText: inputText,
            copyResult: copyResult,
            translateChat: translateChat
        )
    }
    
    public func makeCreateBotScreen(
        context: AccountContext,
        parentBot: EnginePeer.Id,
        initialUsername: String?,
        initialTitle: String?,
        openAutomatically: Bool,
        viaDeeplink: Bool,
        completion: @escaping (EnginePeer.Id?) -> Void
    ) async -> ViewController? {
        return await CreateBotScreen(
            context: context,
            parentBot: parentBot,
            initialUsername: initialUsername,
            initialTitle: initialTitle,
            openAutomatically: openAutomatically,
            viaDeeplink: viaDeeplink,
            completion: completion
        )
    }
    
    public func makeEmojiStatusSelectionController(context: AccountContext, mode: EmojiStatusSelectionControllerMode, sourceView: UIView, emojiContent: Signal<AnyObject, NoError>, currentSelection: Int64?, color: UIColor?, destinationItemView: @escaping () -> UIView?) -> ViewController {
        return EmojiStatusSelectionController(
            context: context,
            mode: mode,
            sourceView: sourceView,
            emojiContent: emojiContent |> map { $0 as! EmojiPagerContentComponent },
            currentSelection: currentSelection,
            color: color,
            destinationItemView: destinationItemView
        )
    }
}

/// The entry the profile opens `peer` with (every profile is v2's since slice 10; the Settings tab, built by
/// `TelegramRootController`, is today's screen until a settings screen of its own replaces it). Nil: a community, which
/// has no profile.
private func profileEntryForPeer(context: AccountContext, peer: EnginePeer, mode: PeerInfoControllerMode) -> ProfileEntry? {
    guard profilePeerHasInfoScreen(peer), let kind = ProfileV2Kind(peer: peer, accountPeerId: context.account.peerId) else {
        return nil
    }
    return profileEntry(profileV2Entry(mode: mode), for: kind)
}

/// `PeerInfoControllerMode` as the entry the v2 profile honours (`ProfileEntry`, tested in PeerInfoPaneNode).
private func profileV2Entry(mode: PeerInfoControllerMode) -> ProfileEntry {
    switch mode {
    case .generic:
        return .generic
    case let .calls(messages):
        return .calls(messages: messages)
    case let .group(sourceMessageId):
        return .group(sourceMessageId: sourceMessageId)
    case let .reaction(messageId):
        return .reaction(messageId: messageId)
    case .gifts:
        return .gifts
    case .groupsInCommon:
        return .groupsInCommon
    case let .monoforum(channelId):
        return .monoforum(channelId: channelId)
    case let .storyAlbum(id):
        return .storyAlbum(id: id)
    case let .giftCollection(id):
        return .giftCollection(id: id)
    case let .media(kind, messageIndex):
        let mappedKind: PeerInfoSwitchToMediaTarget.Kind
        switch kind {
        case .photoVideo:
            mappedKind = .photoVideo
        case .file:
            mappedKind = .file
        }
        return .media(PeerInfoSwitchToMediaTarget(kind: mappedKind, messageIndex: messageIndex))
    case let .forumTopic(thread):
        return .forumTopic(thread)
    case .chatSideList:
        // Saved Messages without its Chats tab for the account (slice 7a, today's `hidesSavedMessagesChats`); `profileEntry`
        // opens every other kind generic, as today's channel branch ignores the mode.
        return .chatSideList
    case .recommendedChannels:
        return .recommendedChannels
    case .upgradableGifts:
        return .upgradableGifts
    case .myProfile:
        return .myProfile
    case .myProfileGifts:
        return .myProfileGifts
    }
}

/// Which screen a profile opens on (`ProfileV2Killswitch.opensProfileV2`, read at every open).
private enum ProfileScreenRoute {
    /// Today's screen (`PeerInfoScreenImpl`).
    case today
    case v2
    /// This device keeps today's screen, but this is a bot: v2 if its profile is its widget page (`botProfileIsWidgetPage`), which
    /// lives there; today's screen otherwise.
    case v2IfBotWidgetPage
}

/// Profile v2 by default (since 2026-12-09); today's screen with Debug Settings ▸ "Profile: legacy screen", except a
/// bot whose profile is its widget page; today's screen for every profile under the server's killswitch.
private func profileScreenRoute(context: AccountContext, peer: EnginePeer) -> ProfileScreenRoute {
    let appConfigurationValue: (String) -> Any? = { key in
        return context.getAppConfigValue(key)
    }
    if ProfileV2Killswitch.opensProfileV2(debugOptOut: context.sharedContext.immediateExperimentalUISettings.profileLegacy, botHasProfileWidget: false, appConfigurationValue: appConfigurationValue) {
        return .v2
    }
    if case let .user(user) = peer, user.botInfo != nil, ProfileV2Killswitch.opensProfileV2(debugOptOut: true, botHasProfileWidget: true, appConfigurationValue: appConfigurationValue) {
        return .v2IfBotWidgetPage
    }
    return .today
}

/// Whether a bot's profile opens as its widget page (`ProfileScreen.updateWidgetPage`'s test): the debug page armed for
/// this open, or a widget in its cached full user while widgets render and the widget API is not parked
/// (`botProfileWidgetApiIsAvailable`). A bot not cached yet has none: its first open on a device that keeps today's screen is today's
/// screen.
@MainActor
private func botProfileIsWidgetPage(context: AccountContext, botId: EnginePeer.Id) async -> Bool {
    if MessageWidgetProfilePageDebug.hasNextOpen {
        return true
    }
    guard botProfileWidgetApiIsAvailable, MessageWidgetAvailability.renderingEnabled else {
        return false
    }
    let cachedData = await context.engine.data.get(TelegramEngine.EngineData.Item.Peer.CachedData(id: botId)).get()
    return (cachedData as? CachedUserData)?.botProfileWidget != nil
}

/// Today's screen for a profile, as the factory built it before Profile v2: while v2 is off (`profileScreenRoute`).
private func peerInfoControllerImpl(context: AccountContext, updatedPresentationData: (PresentationData, Signal<PresentationData, NoError>)?, peer: EnginePeer, mode: PeerInfoControllerMode, avatarInitiallyExpanded: Bool, isOpenedFromChat: Bool, requestsContext: PeerInvitationImportersContext? = nil) -> ViewController? {
    // A community has no profile screen (`peerHasInfoController`).
    guard profilePeerHasInfoScreen(peer) else {
        return nil
    }
    var switchToMediaTarget: PeerInfoSwitchToMediaTarget?
    switch mode {
    case let .media(kind, index):
        let mappedKind: PeerInfoSwitchToMediaTarget.Kind
        switch kind {
        case .photoVideo:
            mappedKind = .photoVideo
        case .file:
            mappedKind = .file
        }
        switchToMediaTarget = PeerInfoSwitchToMediaTarget(kind: mappedKind, messageIndex: index)
    default:
        break
    }

    if case .legacyGroup = peer {
        return PeerInfoScreenImpl(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: isOpenedFromChat, reactionSourceMessageId: nil, callMessages: [], switchToMediaTarget: switchToMediaTarget)
    } else if case .channel = peer {
        var sourceMessageId: EngineMessage.Id?
        var forumTopicThread: ChatReplyThreadMessage?
        var switchToRecommendedChannels = false
        var switchToGiftsTarget: PeerInfoSwitchToGiftsTarget?
        var switchToGroupsInCommon = false
        var switchToStoryFolder: Int64?
        switch mode {
        case let .group(messageId):
            sourceMessageId = messageId
        case let .forumTopic(thread):
            forumTopicThread = thread
        case .recommendedChannels:
            switchToRecommendedChannels = true
        case .gifts:
            switchToGiftsTarget = .generic
        case .upgradableGifts:
            switchToGiftsTarget = .upgradable
        case .groupsInCommon:
            switchToGroupsInCommon = true
        case let .storyAlbum(id):
            switchToStoryFolder = id
        default:
            break
        }
        return PeerInfoScreenImpl(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: isOpenedFromChat, reactionSourceMessageId: nil, sourceMessageId: sourceMessageId, callMessages: [], forumTopicThread: forumTopicThread, switchToRecommendedChannels: switchToRecommendedChannels, switchToGiftsTarget: switchToGiftsTarget, switchToGroupsInCommon: switchToGroupsInCommon, switchToStoryFolder: switchToStoryFolder, switchToMediaTarget: switchToMediaTarget)
    } else if case .user = peer {
        var reactionSourceMessageId: EngineMessage.Id?
        var sourceMessageId: EngineMessage.Id?
        var callMessages: [EngineMessage] = []
        var hintGroupInCommon: EnginePeer.Id?
        var forumTopicThread: ChatReplyThreadMessage?
        var sharedMediaFromForumTopic: (EnginePeer.Id, Int64)?
        var isMyProfile = false
        var switchToGiftsTarget: PeerInfoSwitchToGiftsTarget?
        var switchToGroupsInCommon = false
        var switchToStoryFolder: Int64?
        var hidesSavedMessagesChats = false

        switch mode {
        case let .calls(messages):
            callMessages = messages
        case .generic:
            break
        case let .group(messageId):
            hintGroupInCommon = messageId.peerId
            sourceMessageId = messageId
        case let .reaction(messageId):
            reactionSourceMessageId = messageId
            sourceMessageId = messageId
        case let .forumTopic(thread):
            forumTopicThread = thread
        case .myProfile:
            isMyProfile = true
        case .gifts:
            switchToGiftsTarget = .generic
        case .upgradableGifts:
            isMyProfile = true
            switchToGiftsTarget = .upgradable
        case .myProfileGifts:
            isMyProfile = true
            switchToGiftsTarget = .generic
        case .groupsInCommon:
            switchToGroupsInCommon = true
        case let .monoforum(peerId):
            sharedMediaFromForumTopic = (peerId, peer.id.toInt64())
        case let .storyAlbum(id):
            switchToStoryFolder = id
            if peer.id == context.account.peerId {
                isMyProfile = true
            }
        case let .giftCollection(id):
            switchToGiftsTarget = .collection(id)
            if peer.id == context.account.peerId {
                isMyProfile = true
            }
        case .chatSideList:
            hidesSavedMessagesChats = true
        default:
            break
        }
        return PeerInfoScreenImpl(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: isOpenedFromChat, reactionSourceMessageId: reactionSourceMessageId, sourceMessageId: sourceMessageId, callMessages: callMessages, isMyProfile: isMyProfile, hintGroupInCommon: hintGroupInCommon, forumTopicThread: forumTopicThread, sharedMediaFromForumTopic: sharedMediaFromForumTopic, switchToGiftsTarget: switchToGiftsTarget, switchToGroupsInCommon: switchToGroupsInCommon, switchToStoryFolder: switchToStoryFolder, switchToMediaTarget: switchToMediaTarget, hidesSavedMessagesChats: hidesSavedMessagesChats)
    } else if case .secretChat = peer {
        return PeerInfoScreenImpl(context: context, updatedPresentationData: updatedPresentationData, peerId: peer.id, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: isOpenedFromChat, reactionSourceMessageId: nil, callMessages: [], switchToMediaTarget: switchToMediaTarget)
    }
    return nil
}

private func useFlatModalCallsPresentation(context: AccountContext) -> Bool {
    if let data = context.currentAppConfiguration.with({ $0 }).data, data["ios_killswitch_modalcalls"] != nil {
        return false
    }
    return true
}

private func emojiClearGroupContextController(presentationData: PresentationData, title: String, sourceView: UIView, sourceRect: CGRect, action: @escaping () -> Void) -> ViewController {
    return makeEmojiClearGroupContextController(presentationData: presentationData, title: title, sourceView: sourceView, sourceRect: sourceRect, action: action)
}

/// The feed item's theme: the app's, with a post's buttons titled in the colour of the text around them, as without
/// bubbles (`bubblelessPresentationTheme`). The feed draws no bubble backgrounds, and the bubble lays its buttons out as
/// glass capsules there (`hidesBubbleBackground`); the white made for a wallpaper's plates would vanish on a light
/// capsule. The type icons (↗ on a link) are tinted from the same colour.
private func makeChatMessageFeedItemTheme(_ theme: PresentationTheme) -> PresentationTheme {
    let buttonText = PresentationThemeVariableColor(color: theme.list.itemPrimaryTextColor)
    let message = theme.chat.message.withUpdated(
        incoming: theme.chat.message.incoming.withUpdated(actionButtonsTextColor: buttonText),
        outgoing: theme.chat.message.outgoing.withUpdated(actionButtonsTextColor: buttonText)
    )
    return theme.withUpdated(chat: theme.chat.withUpdated(message: message))
}
