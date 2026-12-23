import PasscodeCore
import PasscodeUI
import LocalAuthentication
import Foundation
import SwiftSignalKit
import TelegramAudio
import UIKit
import TelegramCore
import Display
import DeviceAccess
import TelegramPresentationData
import AccountContext
import LiveLocationManager
import TemporaryCachedPeerDataManager
import PhoneNumberFormat
import TelegramUIPreferences
import TelegramVoip
import TelegramCallsUI
import TelegramBaseController
import AsyncDisplayKit
import PresentationDataUtils
import FetchManagerImpl
import InAppPurchaseManager
import AnimationCache
import MultiAnimationRenderer
import DCTAnimationCacheImpl
import DCTMultiAnimationRendererImpl
import AppBundle
import DirectMediaImageCache
import WalletContext
import WalletConnectScreen
import AlertUI
import MetalEngine
import SupportTemplates
import MessageWidget
import ChatListV2Model
import SettingsModel

private func supportTemplatesUpdateNotificationText(strings: PresentationStrings, fileName: String, delta: SupportTemplatesDelta) -> String {
    let questionText: (SupportTemplatesQuestion) -> String = { question in
        return strings.Support_Templates_NoticeQuestion.replacingOccurrences(of: "{question}", with: question.question)
    }
    let answerText: (SupportTemplatesQuestion) -> String = { question in
        return strings.Support_Templates_NoticeAnswer.replacingOccurrences(of: "{answer}", with: trimmedString(question.value))
    }
    var result = strings.Support_Templates_NoticeTitle.replacingOccurrences(of: "{name}", with: fileName) + "\n\n"
    if !delta.added.isEmpty {
        result += strings.Support_Templates_NoticeAdded + "\n\n"
        for question in delta.added {
            let keys = strings.Support_Templates_NoticeKeys.replacingOccurrences(of: "{keys}", with: question.originalKeys.joined(separator: ", "))
            result += questionText(question) + "\n" + keys + "\n" + answerText(question) + "\n\n"
        }
    }
    if !delta.changed.isEmpty {
        result += strings.Support_Templates_NoticeModified + "\n\n"
        for question in delta.changed {
            result += questionText(question) + "\n" + answerText(question) + "\n\n"
        }
    }
    if !delta.removed.isEmpty {
        result += strings.Support_Templates_NoticeRemoved + "\n\n"
        for question in delta.removed {
            result += questionText(question) + "\n\n"
        }
    }
    result += strings.Support_Templates_NoticeOldFile.replacingOccurrences(of: "{name}", with: fileName)
    return result
}

private final class DeviceSpecificContactImportContext {
    let disposable = MetaDisposable()
    var reference: DeviceContactBasicDataWithReference?
    
    init() {
    }
    
    deinit {
        self.disposable.dispose()
    }
}

private final class DeviceSpecificContactImportContexts {
    private let queue: Queue
    
    private var contexts: [EnginePeer.Id: DeviceSpecificContactImportContext] = [:]
    
    init(queue: Queue) {
        self.queue = queue
    }
    
    deinit {
        assert(self.queue.isCurrent())
    }
    
    func update(account: Account, deviceContactDataManager: DeviceContactDataManager, references: [EnginePeer.Id: DeviceContactBasicDataWithReference]) {
        var validIds = Set<EnginePeer.Id>()
        for (peerId, reference) in references {
            validIds.insert(peerId)
            
            let context: DeviceSpecificContactImportContext
            if let current = self.contexts[peerId] {
                context = current
            } else {
                context = DeviceSpecificContactImportContext()
                self.contexts[peerId] = context
            }
            if context.reference != reference {
                context.reference = reference
                
                let signal = TelegramEngine(account: account).data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                |> map { peer -> String? in
                    if case let .user(user) = peer {
                        return user.phone
                    } else {
                        return nil
                    }
                }
                |> distinctUntilChanged
                |> mapToSignal { phone -> Signal<Never, NoError> in
                    guard let phone = phone else {
                        return .complete()
                    }
                    var found = false
                    let formattedPhone = formatPhoneNumber(phone)
                    for number in reference.basicData.phoneNumbers {
                        if formatPhoneNumber(number.value) == formattedPhone {
                            found = true
                            break
                        }
                    }
                    if !found {
                        return deviceContactDataManager.appendPhoneNumber(DeviceContactPhoneNumberData(label: "_$!<Mobile>!$_", value: formattedPhone), to: reference.stableId)
                        |> ignoreValues
                    } else {
                        return .complete()
                    }
                }
                context.disposable.set(signal.start())
            }
        }
        
        var removeIds: [EnginePeer.Id] = []
        for peerId in self.contexts.keys {
            if !validIds.contains(peerId) {
                removeIds.append(peerId)
            }
        }
        for peerId in removeIds {
            self.contexts.removeValue(forKey: peerId)
        }
    }
}

/// One account's widget switches from its app configuration (read once per configuration: `getAppConfigValue` is
/// expensive), through MessageWidget's one builder, which its tests use too.
private func messageWidgetSwitches(_ data: JSON?) -> MessageWidgetAppConfiguration.Switches {
    return MessageWidgetAppConfiguration.Switches(lookup: { data?[$0] })
}

public final class AccountContextImpl: AccountContext {
    /// This context's entry in the process-wide widget switches (`MessageWidgetAppConfiguration`).
    private let messageWidgetSwitchesOwner = AnyHashable(UUID())

    public let sharedContextImpl: SharedAccountContextImpl
    public var sharedContext: SharedAccountContext {
        return self.sharedContextImpl
    }
    public let account: Account
    public let engine: TelegramEngine
    
    public let fetchManager: FetchManager
    public let prefetchManager: PrefetchManager?
    
    public var keyShortcutsController: KeyShortcutsController?
    
    public let downloadedMediaStoreManager: DownloadedMediaStoreManager
    
    public let liveLocationManager: LiveLocationManager?
    public let wallpaperUploadManager: WallpaperUploadManager?
    private let themeUpdateManager: ThemeUpdateManager?
    public let inAppPurchaseManager: InAppPurchaseManager?
    public let starsContext: StarsContext?
    public let tonContext: StarsContext?
    public let walletContext: WalletContext?
    private let walletTonConnectDisposable = MetaDisposable()
    private let widgetWalletDisposable = MetaDisposable()
    private let walletTonConnectDecisionDisposable = MetaDisposable()
    private var walletTonConnectState: WalletContext.TonConnectState?
    private var walletTonConnectController: ViewController?
    private var walletTonConnectPresentationId: String?
    private var walletTonConnectPresentationToken: UUID?
    private var walletTonConnectDismissedId: String?
    private var walletTonConnectCompletion: ((Result<Void, WalletContext.WalletError>) -> Void)?
    private var walletTonConnectDiagnosticId: UUID?
    private var walletTonConnectDiagnosticController: ViewController?

    public let twoStepAuthData = Promise<TwoStepAuthData?>(nil)
    public let giftAuctionsManager: GiftAuctionsManager?
    public let supportContext: SupportContext?
    public let supportTemplates: SupportTemplatesManager?
    private static var didOfferSupportModeRestart = false
    private var supportModeLostDisposable: Disposable?
    
    public let peerChannelMemberCategoriesContextsManager = PeerChannelMemberCategoriesContextsManager()
    
    public let currentLimitsConfiguration: Atomic<LimitsConfiguration>
    private let _limitsConfiguration = Promise<LimitsConfiguration>()
    public var limitsConfiguration: Signal<LimitsConfiguration, NoError> {
        return self._limitsConfiguration.get()
    }
    
    public var currentContentSettings: Atomic<ContentSettings>
    private let _contentSettings = Promise<ContentSettings>()
    public var contentSettings: Signal<ContentSettings, NoError> {
        return self._contentSettings.get()
    }
    
    public var currentAppConfiguration: Atomic<AppConfiguration>
    private let _appConfiguration = Promise<AppConfiguration>()
    public var appConfiguration: Signal<AppConfiguration, NoError> {
        return self._appConfiguration.get()
    }
    
    public var currentCountriesConfiguration: Atomic<CountriesConfiguration>
    private let _countriesConfiguration = Promise<CountriesConfiguration>()
    public var countriesConfiguration: Signal<CountriesConfiguration, NoError> {
        return self._countriesConfiguration.get()
    }
    
    private var storedPassword: (String, CFAbsoluteTime, SwiftSignalKit.Timer)?
    private var limitsConfigurationDisposable: Disposable?
    private var contentSettingsDisposable: Disposable?
    private var appConfigurationDisposable: Disposable?
    private var countriesConfigurationDisposable: Disposable?
    
    private let deviceSpecificContactImportContexts: QueueLocalObject<DeviceSpecificContactImportContexts>
    private var managedAppSpecificContactsDisposable: Disposable?
    
    private var experimentalUISettingsDisposable: Disposable?
    
    public let cachedGroupCallContexts: AccountGroupCallContextCache
    
    public let animationCache: AnimationCache
    public let animationRenderer: MultiAnimationRenderer
    
    private var animatedEmojiStickersDisposable: Disposable?
    public private(set) var animatedEmojiStickersValue: [String: [StickerPackItem]] = [:]
    private let animatedEmojiStickersPromise = Promise<[String: [StickerPackItem]]>()
    public var animatedEmojiStickers: Signal<[String: [StickerPackItem]], NoError> {
        return self.animatedEmojiStickersPromise.get()
    }

    private var premiumGiftStickersDisposable: Disposable?
    public private(set) var premiumGiftStickersValue: [Int32: StickerPackItem] = [:]
    private let premiumGiftStickersPromise = Promise<[Int32: StickerPackItem]>()
    public var premiumGiftStickers: Signal<[Int32: StickerPackItem], NoError> {
        return self.premiumGiftStickersPromise.get()
    }

    private var tonGiftStickersDisposable: Disposable?
    public private(set) var tonGiftStickersValue: [Int32: StickerPackItem] = [:]
    private let tonGiftStickersPromise = Promise<[Int32: StickerPackItem]>()
    public var tonGiftStickers: Signal<[Int32: StickerPackItem], NoError> {
        return self.tonGiftStickersPromise.get()
    }
    
    private var additionalAnimatedEmojiStickersPromise: Promise<[String: [Int: StickerPackItem]]>?
    public var additionalAnimatedEmojiStickers: Signal<[String: [Int: StickerPackItem]], NoError> {
        let additionalAnimatedEmojiStickersPromise: Promise<[String: [Int: StickerPackItem]]>
        if let current = self.additionalAnimatedEmojiStickersPromise {
            additionalAnimatedEmojiStickersPromise = current
        } else {
            additionalAnimatedEmojiStickersPromise = Promise<[String: [Int: StickerPackItem]]>()
            self.additionalAnimatedEmojiStickersPromise = additionalAnimatedEmojiStickersPromise
            additionalAnimatedEmojiStickersPromise.set(self.engine.stickers.loadedStickerPack(reference: .animatedEmojiAnimations, forceActualized: false)
            |> map { animatedEmoji -> [String: [Int: StickerPackItem]] in
                let sequence = "0️⃣1️⃣2️⃣3️⃣4️⃣5️⃣6️⃣7️⃣8️⃣9️⃣".strippedEmoji
                var animatedEmojiStickers: [String: [Int: StickerPackItem]] = [:]
                switch animatedEmoji {
                case let .result(_, items, _):
                    for item in items {
                        let indexKeys = item.getStringRepresentationsOfIndexKeys()
                        if indexKeys.count > 1, let first = indexKeys.first, let last = indexKeys.last {
                            let emoji: String?
                            let indexEmoji: String?
                            if sequence.contains(first.strippedEmoji) {
                                emoji = last
                                indexEmoji = first
                            } else if sequence.contains(last.strippedEmoji) {
                                emoji = first
                                indexEmoji = last
                            } else {
                                emoji = nil
                                indexEmoji = nil
                            }
                            
                            if let emoji = emoji?.strippedEmoji, let indexEmoji = indexEmoji?.strippedEmoji.first, let strIndex = sequence.firstIndex(of: indexEmoji) {
                                let index = sequence.distance(from: sequence.startIndex, to: strIndex)
                                if animatedEmojiStickers[emoji] != nil {
                                    animatedEmojiStickers[emoji]![index] = item
                                } else {
                                    animatedEmojiStickers[emoji] = [index: item]
                                }
                            }
                        }
                    }
                default:
                    break
                }
                return animatedEmojiStickers
            })
        }
        return additionalAnimatedEmojiStickersPromise.get()
    }
    
    private var availableReactionsValue: Promise<AvailableReactions?>?
    public var availableReactions: Signal<AvailableReactions?, NoError> {
        let availableReactionsValue: Promise<AvailableReactions?>
        if let current = self.availableReactionsValue {
            availableReactionsValue = current
        } else {
            availableReactionsValue = Promise<AvailableReactions?>()
            self.availableReactionsValue = availableReactionsValue
            availableReactionsValue.set(self.engine.stickers.availableReactions())
        }
        return availableReactionsValue.get()
    }
    
    private var availableMessageEffectsValue: Promise<AvailableMessageEffects?>?
    public var availableMessageEffects: Signal<AvailableMessageEffects?, NoError> {
        let availableMessageEffectsValue: Promise<AvailableMessageEffects?>
        if let current = self.availableMessageEffectsValue {
            availableMessageEffectsValue = current
        } else {
            availableMessageEffectsValue = Promise<AvailableMessageEffects?>()
            self.availableMessageEffectsValue = availableMessageEffectsValue
            availableMessageEffectsValue.set(self.engine.stickers.availableMessageEffects())
        }
        return availableMessageEffectsValue.get()
    }
    
    private var userLimitsConfigurationDisposable: Disposable?
    public private(set) var userLimits: EngineConfiguration.UserLimits
    
    private var peerNameColorsConfigurationDisposable: Disposable?
    public private(set) var peerNameColors: PeerNameColors
    
    private var audioTranscriptionTrialDisposable: Disposable?
    public private(set) var audioTranscriptionTrial: AudioTranscription.TrialState
    
    public private(set) var isPremium: Bool
    
    private var isFrozenDisposable: Disposable?
    public private(set) var isFrozen: Bool
    
    public let imageCache: AnyObject?
    
    /// `premium`, the stored account peer's Premium status and the user limits for it, seeds `isPremium` and `userLimits`
    /// until the account peer's subscription delivers them; without it they start as a non-Premium account's defaults.
    public init(sharedContext: SharedAccountContextImpl, account: Account, limitsConfiguration: LimitsConfiguration, contentSettings: ContentSettings, appConfiguration: AppConfiguration, availableReplyColors: EngineAvailableColorOptions, availableProfileColors: EngineAvailableColorOptions, premium: (isPremium: Bool, userLimits: EngineConfiguration.UserLimits)? = nil, temp: Bool = false)
    {
        self.sharedContextImpl = sharedContext
        self.account = account
        self.engine = TelegramEngine(account: account)
        self.supportContext = account.supportContext
        if sharedContext.applicationBindings.isMainApp && !temp && account.supportContext != nil {
            let engine = self.engine
            let currentPresentationData = sharedContext.currentPresentationData
            let supportTemplates = SupportTemplatesManager(folderPath: account.basePath + "/TEMPLATES", fetch: supportTemplatesUrlSessionFetch(), notify: { fileName, delta in
                let texts = supportTemplatesNotificationParts(supportTemplatesUpdateNotificationText(strings: currentPresentationData.with { $0 }.strings, fileName: fileName, delta: delta))
                let _ = engine.messages.addSupportLocalNotification(texts: texts).startStandalone()
            }, log: { text in
                Logger.shared.log("SupportTemplates", text)
            })
            supportTemplates.reload()
            self.supportTemplates = supportTemplates
        } else {
            self.supportTemplates = nil
        }
        
        self.imageCache = DirectMediaImageCache(account: account)
        
        self.userLimits = premium?.userLimits ?? EngineConfiguration.UserLimits(UserLimitsConfiguration.defaultValue)
        self.peerNameColors = PeerNameColors.with(availableReplyColors: availableReplyColors, availableProfileColors: availableProfileColors)
        self.audioTranscriptionTrial = AudioTranscription.TrialState.defaultValue
        self.isPremium = premium?.isPremium ?? false
        self.isFrozen = false
        
        self.downloadedMediaStoreManager = DownloadedMediaStoreManagerImpl(postbox: account.postbox, accountManager: sharedContext.accountManager)
        
        if let locationManager = self.sharedContextImpl.locationManager {
            self.liveLocationManager = LiveLocationManagerImpl(engine: self.engine, locationManager: locationManager, inForeground: sharedContext.applicationBindings.applicationInForeground)
        } else {
            self.liveLocationManager = nil
        }
        self.fetchManager = FetchManagerImpl(postbox: account.postbox, storeManager: self.downloadedMediaStoreManager)
        if sharedContext.applicationBindings.isMainApp && !temp {
            self.prefetchManager = PrefetchManagerImpl(sharedContext: sharedContext, account: account, engine: self.engine, fetchManager: self.fetchManager)
            self.wallpaperUploadManager = WallpaperUploadManagerImpl(sharedContext: sharedContext, account: account, presentationData: sharedContext.presentationData)
            self.themeUpdateManager = ThemeUpdateManagerImpl(sharedContext: sharedContext, account: account)
            
            self.inAppPurchaseManager = InAppPurchaseManager(engine: .authorized(self.engine))
            self.starsContext = self.engine.payments.peerStarsContext()
            self.tonContext = self.engine.payments.peerTonContext()
            let accountIsCurrent = sharedContext.activeAccountContexts
            |> map { primary, _, _ in
                return primary?.account.id == account.id
            }
            |> distinctUntilChanged
            let networkAvailable = account.networkState
            |> map { state -> Bool in
                if case .waitingForNetwork = state {
                    return false
                } else {
                    return true
                }
            }
            |> distinctUntilChanged
            let environment = account.testingEnvironment ? "test" : "production"
            self.walletContext = WalletContext(
                engine: self.engine,
                storageNamespace: "telegram.\(environment).\(UInt64(bitPattern: account.peerId.toInt64()))",
                applicationInForeground: sharedContext.applicationBindings.applicationInForeground,
                accountIsCurrent: accountIsCurrent,
                networkAvailable: networkAvailable,
                applicationIsPasscodeLocked: sharedContext.appLockContext.isPasscodeLocked
            )
            self.giftAuctionsManager = GiftAuctionsManager(account: account)
        } else {
            self.prefetchManager = nil
            self.wallpaperUploadManager = nil
            self.themeUpdateManager = nil
            self.inAppPurchaseManager = nil
            self.starsContext = nil
            self.tonContext = nil
            self.walletContext = nil
            self.giftAuctionsManager = nil
        }
        
        self.account.stateManager.starsContext = self.starsContext
        self.account.stateManager.tonContext = self.starsContext
                
        self.cachedGroupCallContexts = AccountGroupCallContextCacheImpl()
        
        let cacheStorageBox = self.account.postbox.mediaBox.cacheStorageBox
        self.animationCache = DCTAnimationCacheImpl(basePath: self.engine.resources.mediaBasePath + "/animation-cache", allocateTempFile: {
            return EngineTempBox.shared.tempFile(fileName: "file").path
        }, updateStorageStats: { path, size in
            if let pathData = path.data(using: .utf8) {
                cacheStorageBox.update(id: pathData, size: size)
            }
        })
        self.animationRenderer = DCTMultiAnimationRendererImpl()
        (self.animationRenderer as? DCTMultiAnimationRendererImpl)?.useYuvA = sharedContext.immediateExperimentalUISettings.compressedEmojiCache
        MessageWidgetIsolation.usesExtension = sharedContext.immediateExperimentalUISettings.widgetsInExtension
        MessageWidgetEngine.debugOverride = MessageWidgetEngine.Override(rawValue: sharedContext.immediateExperimentalUISettings.widgetEngine) ?? .server
        
        let updatedLimitsConfiguration = self.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.limitsConfiguration))
        |> map { preferences -> LimitsConfiguration in
            return preferences?.get(LimitsConfiguration.self) ?? LimitsConfiguration.defaultValue
        }
        
        self.currentLimitsConfiguration = Atomic(value: limitsConfiguration)
        self._limitsConfiguration.set(.single(limitsConfiguration) |> then(updatedLimitsConfiguration))
        
        let currentLimitsConfiguration = self.currentLimitsConfiguration
        self.limitsConfigurationDisposable = (self._limitsConfiguration.get()
        |> deliverOnMainQueue).start(next: { value in
            let _ = currentLimitsConfiguration.swap(value)
        })
        
        let updatedContentSettings = getContentSettings(postbox: account.postbox)
        self.currentContentSettings = Atomic(value: contentSettings)
        self._contentSettings.set(.single(contentSettings) |> then(updatedContentSettings))
        
        let currentContentSettings = self.currentContentSettings
        self.contentSettingsDisposable = (self._contentSettings.get()
        |> deliverOnMainQueue).start(next: { value in
            let _ = currentContentSettings.swap(value)
        })
        
        let updatedAppConfiguration = getAppConfiguration(engine: self.engine)
        self.currentAppConfiguration = Atomic(value: appConfiguration)
        self._appConfiguration.set(.single(appConfiguration) |> then(updatedAppConfiguration))
        // The widget switches are process-wide and the configuration is this account's: each live account sets its own,
        // the strictest applies, and a temporary context sets none (its default configuration turned isolation off).
        MessageWidgetIsolationLog.appLogger = { line in
            Logger.shared.log("MessageWidget", line)
        }
        let messageWidgetSwitchesOwner = self.messageWidgetSwitchesOwner
        if !temp {
            MessageWidgetAppConfiguration.set(messageWidgetSwitches(appConfiguration.data), owner: messageWidgetSwitchesOwner)
        }
                
        let currentAppConfiguration = self.currentAppConfiguration
        self.appConfigurationDisposable = (self._appConfiguration.get()
        |> deliverOnMainQueue).start(next: { value in
            let _ = currentAppConfiguration.swap(value)
            
            // Switches off the on-disk archive of compiled Metal pipelines (now, and on later launches until the key
            // is removed); pipelines are then compiled on first use as before.
            MetalEngine.shared.pipelineCache.setArchiveDisabled(value.data?["ios_killswitch_disable_metal_pipeline_cache"] != nil)

            // The concurrent audio session's killswitch, for the next launch: the session is chosen before any
            // configuration loads (`ConcurrentAudioSessionSwitch`). A test-server account's configuration is not
            // production's, and a fresh store's default configuration states nothing.
            if !temp, !account.testingEnvironment, let killswitch = ConcurrentAudioSessionSwitch.serverKillswitch(hasServerConfiguration: value.data != nil, appConfigurationValue: { key in
                return value.data?[key]
            }) {
                ConcurrentAudioSessionSwitch.rememberKillswitch(killswitch)
            }
            
            // Chat list v2's killswitch as this account's server stated it, for the launch after a login or Clear
            // Database, whose configuration is the default until the server's arrives (`ChatListV2SwitchMemory`). A
            // test-server account's configuration is not production's, so it is not remembered.
            if !temp, !account.testingEnvironment, let killswitch = ChatListV2Switch.serverKillswitch(hasServerConfiguration: value.data != nil, appConfigurationValue: { key in
                return value.data?[key]
            }) {
                ChatListV2SwitchMemory().remember(killswitch, accountId: account.id.int64)
            }
            // Settings v2's killswitch, kept the same way (`SettingsV2SwitchMemory`).
            if !temp, !account.testingEnvironment, let killswitch = SettingsV2Switch.serverKillswitch(hasServerConfiguration: value.data != nil, appConfigurationValue: { key in
                return value.data?[key]
            }) {
                SettingsV2SwitchMemory().remember(killswitch, accountId: account.id.int64)
            }
            
            // Read here once per configuration: bubble layout reads the flags on every pass, on any thread.
            if !temp {
                MessageWidgetAppConfiguration.set(messageWidgetSwitches(value.data), owner: messageWidgetSwitchesOwner)
            }
            
            guard let data = appConfiguration.data else {
                return
            }
            
            if data["ios_killswitch_contact_diffing"] != nil {
                sharedDisableDeviceContactDataDiffing = true
            }
            
            if let url = data["ios_update_url"] as? String, !url.isEmpty {
                let _ = (sharedContext.accountManager.transaction { transaction -> Void in
                    transaction.updateSharedData(ApplicationSpecificSharedDataKeys.updateSettings, { _ in
                        return EnginePreferencesEntry(UpdateSettings(url: url))
                    })
                }).start()
            }
        })
                
        let queue = Queue()
        self.deviceSpecificContactImportContexts = QueueLocalObject(queue: queue, generate: {
            return DeviceSpecificContactImportContexts(queue: queue)
        })
        
        let langCode = sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode
        self.currentCountriesConfiguration = Atomic(value: CountriesConfiguration(countries: loadCountryCodes()))
        if !temp {
            let currentCountriesConfiguration = self.currentCountriesConfiguration
            self.countriesConfigurationDisposable = (self.engine.localization.getCountriesList(accountManager: sharedContext.accountManager, langCode: langCode)
            |> deliverOnMainQueue).start(next: { [weak self] value in
                let configuration = CountriesConfiguration(countries: value)
                let _ = currentCountriesConfiguration.swap(configuration)
                self?._countriesConfiguration.set(.single(configuration))
            })
        }
        
        if let contactDataManager = sharedContext.contactDataManager {
            let deviceSpecificContactImportContexts = self.deviceSpecificContactImportContexts
            self.managedAppSpecificContactsDisposable = (contactDataManager.appSpecificReferences()
            |> deliverOn(queue)).start(next: { appSpecificReferences in
                deviceSpecificContactImportContexts.with { context in
                    context.update(account: account, deviceContactDataManager: contactDataManager, references: appSpecificReferences)
                }
            })
        }
        
        account.callSessionManager.updateVersions(versions: PresentationCallManagerImpl.voipVersions(includeExperimental: true, includeReference: true).map { version, supportsVideo -> CallSessionManagerImplementationVersion in
            CallSessionManagerImplementationVersion(version: version, supportsVideo: supportsVideo)
        })
        
        self.animatedEmojiStickersDisposable = (self.engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false)
        |> map { animatedEmoji -> [String: [StickerPackItem]] in
            var animatedEmojiStickers: [String: [StickerPackItem]] = [:]
            switch animatedEmoji {
                case let .result(_, items, _):
                    for item in items {
                        if let emoji = item.getStringRepresentationsOfIndexKeys().first {
                            animatedEmojiStickers[emoji.basicEmoji.0] = [item]
                            let strippedEmoji = emoji.basicEmoji.0.strippedEmoji
                            if animatedEmojiStickers[strippedEmoji] == nil {
                                animatedEmojiStickers[strippedEmoji] = [item]
                            }
                        }
                    }
                default:
                    break
            }
            return animatedEmojiStickers
        }
        |> deliverOnMainQueue).start(next: { [weak self] stickers in
            guard let strongSelf = self else {
                return
            }
            strongSelf.animatedEmojiStickersValue = stickers
            strongSelf.animatedEmojiStickersPromise.set(.single(stickers))
        })

        self.premiumGiftStickersDisposable = (self.engine.stickers.loadedStickerPack(reference: .premiumGifts, forceActualized: false)
        |> map { premiumGifts -> [Int32: StickerPackItem] in
            let durations: [Int32] = [1, 3, 6, 12, 24]
            var premiumGiftStickers: [Int32: StickerPackItem] = [:]
            if case let .result(_, items, _) = premiumGifts {
                for item in items {
                    var displayText: String?
                    for attribute in item.file._parse().attributes {
                        if case let .Sticker(value, _, _) = attribute {
                            displayText = value
                            break
                        }
                    }
                    if let value = displayText?.unicodeScalars.first?.value, value >= 49 && value <= 53 {
                        premiumGiftStickers[durations[Int(value - 49)]] = item
                    }
                }
            }
            return premiumGiftStickers
        }
        |> deliverOnMainQueue).start(next: { [weak self] stickers in
            guard let strongSelf = self else {
                return
            }
            strongSelf.premiumGiftStickersValue = stickers
            strongSelf.premiumGiftStickersPromise.set(.single(stickers))
        })

        self.tonGiftStickersDisposable = (self.engine.stickers.loadedStickerPack(reference: .tonGifts, forceActualized: false)
        |> map { tonGifts -> [Int32: StickerPackItem] in
            let dividers: [Int32] = [0, 10, 50]
            var tonGiftStickers: [Int32: StickerPackItem] = [:]
            if case let .result(_, items, _) = tonGifts {
                for item in items {
                    var displayText: String?
                    for attribute in item.file._parse().attributes {
                        if case let .Sticker(value, _, _) = attribute {
                            displayText = value
                            break
                        }
                    }
                    if let value = displayText?.unicodeScalars.first?.value, value >= 49 && value <= 51 {
                        tonGiftStickers[dividers[Int(value - 49)]] = item
                    }
                }
            }
            return tonGiftStickers
        }
        |> deliverOnMainQueue).start(next: { [weak self] stickers in
            guard let strongSelf = self else {
                return
            }
            strongSelf.tonGiftStickersValue = stickers
            strongSelf.tonGiftStickersPromise.set(.single(stickers))
        })
        
        self.userLimitsConfigurationDisposable = (self.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
        |> mapToSignal { peer -> Signal<(Bool, EngineConfiguration.UserLimits), NoError> in
            let isPremium = peer?.isPremium ?? false
            return self.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: isPremium))
            |> map { userLimits in
                return (isPremium, userLimits)
            }
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] isPremium, userLimits in
            guard let self = self else {
                return
            }
            self.isPremium = isPremium
            self.userLimits = userLimits
        })
        
        self.peerNameColorsConfigurationDisposable = (combineLatest(
            self.engine.accountData.observeAvailableColorOptions(scope: .replies),
            self.engine.accountData.observeAvailableColorOptions(scope: .profile)
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] availableReplyColors, availableProfileColors in
            guard let self = self else {
                return
            }
            self.peerNameColors = PeerNameColors.with(availableReplyColors: availableReplyColors, availableProfileColors: availableProfileColors)
        })
        
        self.audioTranscriptionTrialDisposable = (self.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: account.peerId))
        |> mapToSignal { peer -> Signal<AudioTranscription.TrialState, NoError> in
            let isPremium = peer?.isPremium ?? false
            if isPremium {
                return .single(AudioTranscription.TrialState(cooldownUntilTime: nil, remainingCount: 1))
            } else {
                return self.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.AudioTranscriptionTrial())
            }
        }
        |> deliverOnMainQueue).startStrict(next: { [weak self] audioTranscriptionTrial in
            guard let self = self else {
                return
            }
            self.audioTranscriptionTrial = audioTranscriptionTrial
        })
        
        self.isFrozenDisposable = (self.appConfiguration
        |> map { appConfiguration in
            return AccountFreezeConfiguration.with(appConfiguration: appConfiguration).freezeUntilDate != nil
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] isFrozen in
            guard let self = self else {
                return
            }
            self.isFrozen = isFrozen
        })
        
        self.experimentalUISettingsDisposable = (sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.experimentalUISettings])
        |> deliverOnMainQueue).start(next: { [weak self] sharedData in
            guard let self else {
                return
            }
            guard let settings = sharedData.entries[ApplicationSpecificSharedDataKeys.experimentalUISettings]?.get(ExperimentalUISettings.self) else {
                return
            }
            (self.animationRenderer as? DCTMultiAnimationRendererImpl)?.useYuvA = settings.compressedEmojiCache
            // Debug Settings ▸ "Widgets in the runtime extension": widgets booted from now on.
            MessageWidgetIsolation.usesExtension = settings.widgetsInExtension
            MessageWidgetEngine.debugOverride = MessageWidgetEngine.Override(rawValue: settings.widgetEngine) ?? .server
        })

        self.twoStepAuthData.set(
            .single(nil)
            |> then(
                self.engine.auth.twoStepAuthData()
                |> map(Optional.init)
                |> `catch` { _ -> Signal<TwoStepAuthData?, NoError> in
                    return .single(nil)
                }
            )
        )

        if sharedContext.applicationBindings.isMainApp && !temp && !account.isSupportUser {
            self.supportModeLostDisposable = self.watchForLostSupportMode()
        }

        if let walletContext = self.walletContext {
            self.account.walletTransferTasksRunning.set(walletContext.hasTransferBackgroundTasks)
            // widget-sandbox v0.5.0 (sdk-v1 §5.13): message widgets get the wallet where it is available to this user
            // (wallet_available) and this device can sign for it (the user's call of 2026-10-30).
            let widgetWalletAccountId = self.account.peerId.id._internalGetInt64Value()
            let widgetWalletOwner = ObjectIdentifier(self)
            self.widgetWalletDisposable.set((combineLatest(
                self._appConfiguration.get() |> map { WalletConfiguration.with(appConfiguration: $0).isAvailable } |> distinctUntilChanged,
                walletContext.widgetWalletReady
            )
            |> deliverOnMainQueue).start(next: { isAvailable, isReady in
                MessageWidgetWalletAvailability.set(isAvailable && isReady, accountId: widgetWalletAccountId, owner: widgetWalletOwner)
            }))
            self.walletTonConnectDisposable.set((walletContext.tonConnectState
            |> deliverOnMainQueue).start(next: { [weak self] state in
                self?.updateWalletTonConnectPresentation(state)
            }))
            walletContext.setAuthorizationPresenter { [weak self] request in
                guard let self else {
                    throw PasscodeError.cancelled
                }
                if request.reason == "TON Connect" {
                    let canPresent = await MainActor.run {
                        WalletConfiguration.with(appConfiguration: self.currentAppConfiguration.with { $0 }).isAvailable
                            || self.walletTonConnectPresentationId != nil
                            || self.walletTonConnectState?.active?.status == .processing
                    }
                    guard canPresent else {
                        throw PasscodeError.cancelled
                    }
                }
                let settings = try walletProtectionSettings()
                let authenticateBiometrics: ((LAContext) throws -> PasscodeSession)?
                if settings.enabled && settings.biometricsEnabled {
                    authenticateBiometrics = { context in
                        try authenticateWalletBiometrics(namespace: request.namespace, lifetime: request.lifetime, context: context)
                    }
                } else {
                    authenticateBiometrics = nil
                }
                return try await requestPasscodeAuthentication(context: self, scope: .resource(namespace: request.namespace), lifetime: request.lifetime, biometricReason: self.sharedContext.currentPresentationData.with { $0 }.strings.Wallet_AuthenticationReason, authenticateBiometrics: authenticateBiometrics)
            }
        }
    }

    deinit {
        MessageWidgetAppConfiguration.set(nil, owner: self.messageWidgetSwitchesOwner)
        if self.walletContext != nil {
            self.account.walletTransferTasksRunning.set(.single(false))
        }
        self.walletTonConnectDisposable.dispose()
        self.widgetWalletDisposable.dispose()
        if self.walletContext != nil {
            MessageWidgetWalletAvailability.release(accountId: self.account.peerId.id._internalGetInt64Value(), owner: ObjectIdentifier(self))
        }
        self.walletTonConnectDecisionDisposable.dispose()
        self.limitsConfigurationDisposable?.dispose()
        self.managedAppSpecificContactsDisposable?.dispose()
        self.contentSettingsDisposable?.dispose()
        self.appConfigurationDisposable?.dispose()
        self.countriesConfigurationDisposable?.dispose()
        self.experimentalUISettingsDisposable?.dispose()
        self.animatedEmojiStickersDisposable?.dispose()
        self.premiumGiftStickersDisposable?.dispose()
        self.tonGiftStickersDisposable?.dispose()
        self.userLimitsConfigurationDisposable?.dispose()
        self.peerNameColorsConfigurationDisposable?.dispose()
        self.isFrozenDisposable?.dispose()
        self.supportModeLostDisposable?.dispose()
    }
    
    private func watchForLostSupportMode() -> Disposable {
        let accountId = self.account.id
        let isSupportUser = self.account.isSupportUser
        let activeAccountContexts = self.sharedContext.activeAccountContexts
        return (self.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: self.account.peerId))
        |> map { peer -> String? in
            if case let .user(user) = peer {
                return user.phone
            }
            return nil
        }
        |> filter { phone in
            return phone != nil
        }
        |> take(1)
        |> filter { phone in
            return supportModeWasLost(phone: phone, isSupportUser: isSupportUser)
        }
        |> mapToSignal { _ -> Signal<Void, NoError> in
            return activeAccountContexts
            |> filter { primary, _, _ in
                return primary?.account.id == accountId
            }
            |> take(1)
            |> map { _ -> Void in
                return Void()
            }
        }
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.presentSupportModeLost()
        })
    }
    
    private func presentSupportModeLost() {
        if AccountContextImpl.didOfferSupportModeRestart {
            return
        }
        AccountContextImpl.didOfferSupportModeRestart = true
        
        let presentationData = self.sharedContext.currentPresentationData.with { $0 }
        self.sharedContext.mainWindow?.present(textAlertController(context: self, title: presentationData.strings.Support_Mode_LostTitle, text: presentationData.strings.Support_Mode_LostText, actions: [TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .defaultAction, title: presentationData.strings.Support_Mode_LostRestart, action: {
            exit(0)
        })]), on: .root)
    }
    
    public func storeSecureIdPassword(password: String) {
        self.storedPassword?.2.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: 1.0 * 60.0 * 60.0, repeat: false, completion: { [weak self] in
            self?.storedPassword = nil
        }, queue: Queue.mainQueue())
        self.storedPassword = (password, CFAbsoluteTimeGetCurrent(), timer)
        timer.start()
    }
    
    public func getStoredSecureIdPassword() -> String? {
        if let (password, timestamp, timer) = self.storedPassword {
            if CFAbsoluteTimeGetCurrent() > timestamp + 1.0 * 60.0 * 60.0 {
                timer.invalidate()
                self.storedPassword = nil
            }
            return password
        } else {
            return nil
        }
    }
    
    public func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> EngineChatLocationInput {
        switch location {
        case let .peer(peerId):
            return .peer(peerId: peerId, threadId: nil)
        case let .replyThread(data):
            if data.isForumPost || data.peerId.namespace != Namespaces.Peer.CloudChannel {
                return .peer(peerId: data.peerId, threadId: data.threadId)
            } else {
                let context = chatLocationContext(holder: contextHolder, account: self.account, data: data)
                return .thread(peerId: data.peerId, threadId: data.threadId, data: context.state)
            }
        case .customChatContents:
            preconditionFailure()
        }
    }
    
    public func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<EngineMessage.Id?, NoError> {
        switch location {
        case .peer:
            return .single(nil)
        case let .replyThread(data):
            if data.isForumPost, let peerId = location.peerId {
                return self.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: data.peerId, threadId: data.threadId))
                |> map { threadData -> EngineMessage.Id? in
                    if let threadData {
                        return EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: threadData.maxOutgoingReadId)
                    } else {
                        return nil
                    }
                }
            } else if data.peerId.namespace == Namespaces.Peer.CloudChannel {
                let context = chatLocationContext(holder: contextHolder, account: self.account, data: data)
                return context.maxReadOutgoingMessageId
            } else {
                return .single(nil)
            }
        case .customChatContents:
            return .single(nil)
        }
    }

    public func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> {
        switch location {
        case let .peer(peerId):
            return self.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.PeerUnreadCount(id: peerId, handleThreads: false))
        case let .replyThread(data):
            if data.isForumPost {
                return self.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ThreadInfo(peerId: data.peerId, threadId: data.threadId))
                |> map { threadData -> Int in
                    if let threadData {
                        return Int(threadData.incomingUnreadCount)
                    } else {
                        return 0
                    }
                }
            } else if data.peerId.namespace != Namespaces.Peer.CloudChannel {
                return .single(0)
            } else {
                let context = chatLocationContext(holder: contextHolder, account: self.account, data: data)
                return context.unreadCount
            }
        case .customChatContents:
            return .single(0)
        }
    }
    
    public func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: EngineMessage.Index) {
        switch location {
        case .peer:
            let _ = self.engine.messages.applyMaxReadIndexInteractively(index: messageIndex).start()
        case let .replyThread(data):
            let context = chatLocationContext(holder: contextHolder, account: self.account, data: data)
            context.applyMaxReadIndex(messageIndex: messageIndex)
        case .customChatContents:
            break
        }
    }
    
    public func scheduleGroupCall(peerId: EnginePeer.Id, parentController: ViewController) {
        let _ = self.sharedContext.callManager?.scheduleGroupCall(context: self, peerId: peerId, endCurrentIfAny: true, parentController: parentController)
    }
    
    public func joinGroupCall(peerId: EnginePeer.Id, invite: String?, requestJoinAsPeerId: ((@escaping (EnginePeer.Id?) -> Void) -> Void)?, activeCall: EngineGroupCallDescription) {
        let callResult = self.sharedContext.callManager?.joinGroupCall(context: self, peerId: peerId, invite: invite, requestJoinAsPeerId: requestJoinAsPeerId, initialCall: activeCall, endCurrentIfAny: false)
        if let callResult = callResult, case let .alreadyInProgress(currentCallType) = callResult {
            if case let .peer(currentPeerId) = currentCallType, currentPeerId == peerId {
                self.sharedContext.navigateToCurrentCall()
            } else {
                let dataInput: Signal<(EnginePeer?, EnginePeer?), NoError>
                if case let .peer(currentPeerId) = currentCallType, let currentPeerId {
                    dataInput = self.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
                        TelegramEngine.EngineData.Item.Peer.Peer(id: currentPeerId)
                    )
                } else {
                    dataInput = self.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                    )
                    |> map { peer -> (EnginePeer?, EnginePeer?) in
                        return (peer, nil)
                    }
                }
                
                let _ = (dataInput
                |> deliverOnMainQueue).start(next: { [weak self] peer, current in
                    guard let strongSelf = self else {
                        return
                    }
                    guard let peer = peer else {
                        return
                    }
                    let presentationData = strongSelf.sharedContext.currentPresentationData.with { $0 }
                    if let current = current {
                        switch current {
                        case .channel, .legacyGroup:
                            let title: String
                            let text: String
                            if case let .channel(channel) = current, case .broadcast = channel.info {
                                title = presentationData.strings.Call_LiveStreamInProgressTitle
                                text = presentationData.strings.Call_LiveStreamInProgressMessage(current.compactDisplayTitle, peer.compactDisplayTitle).string
                            } else {
                                title = presentationData.strings.Call_VoiceChatInProgressTitle
                                text = presentationData.strings.Call_VoiceChatInProgressMessage(current.compactDisplayTitle, peer.compactDisplayTitle).string
                            }

                            strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: title, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                                guard let strongSelf = self else {
                                    return
                                }
                                let _ = strongSelf.sharedContext.callManager?.joinGroupCall(context: strongSelf, peerId: peer.id, invite: invite, requestJoinAsPeerId: requestJoinAsPeerId, initialCall: activeCall, endCurrentIfAny: true)
                            })]), on: .root)
                        default:
                            let text: String
                            if case let .channel(channel) = peer, case .broadcast = channel.info {
                                text = presentationData.strings.Call_CallInProgressLiveStreamMessage(current.compactDisplayTitle, peer.compactDisplayTitle).string
                            } else {
                                text = presentationData.strings.Call_CallInProgressVoiceChatMessage(current.compactDisplayTitle, peer.compactDisplayTitle).string
                            }
                            strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: presentationData.strings.Call_CallInProgressTitle, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                                guard let strongSelf = self else {
                                    return
                                }
                                let _ = strongSelf.sharedContext.callManager?.joinGroupCall(context: strongSelf, peerId: peer.id, invite: invite, requestJoinAsPeerId: requestJoinAsPeerId, initialCall: activeCall, endCurrentIfAny: true)
                            })]), on: .root)
                        }
                    } else {
                        strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: presentationData.strings.Call_CallInProgressTitle, text: presentationData.strings.Call_ExternalCallInProgressMessage, actions: [TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                        })]), on: .root)
                    }
                })
            }
        }
    }
    
    public func joinConferenceCall(call: JoinCallLinkInformation, isVideo: Bool, unmuteByDefault: Bool) {
        guard let callManager = self.sharedContext.callManager else {
            return
        }
        let result = callManager.joinConferenceCall(
            accountContext: self,
            initialCall: EngineGroupCallDescription(
                id: call.id,
                accessHash: call.accessHash,
                title: nil,
                scheduleTimestamp: nil,
                subscribedToScheduled: false,
                isStream: false
            ),
            reference: call.reference,
            beginWithVideo: isVideo,
            invitePeerIds: [],
            endCurrentIfAny: false,
            unmuteByDefault: unmuteByDefault
        )
        if case let .alreadyInProgress(currentCallType) = result {
            let dataInput: Signal<EnginePeer?, NoError>
            if case let .peer(currentPeerId) = currentCallType, let currentPeerId {
                dataInput = self.engine.data.get(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: currentPeerId)
                )
            } else {
                dataInput = .single(nil)
            }
            
            let _ = (dataInput
            |> deliverOnMainQueue).start(next: { [weak self] current in
                guard let strongSelf = self else {
                    return
                }
                let presentationData = strongSelf.sharedContext.currentPresentationData.with { $0 }
                if let current = current {
                    switch current {
                    case .channel, .legacyGroup:
                        let title: String
                        let text: String
                        if case let .channel(channel) = current, case .broadcast = channel.info {
                            title = presentationData.strings.Call_LiveStreamInProgressTitle
                            text = presentationData.strings.Call_LiveStreamInProgressConferenceMessage(current.compactDisplayTitle).string
                        } else {
                            title = presentationData.strings.Call_VoiceChatInProgressTitle
                            text = presentationData.strings.Call_VoiceChatInProgressConferenceMessage(current.compactDisplayTitle).string
                        }

                        strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: title, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                            guard let self else {
                                return
                            }
                            let _ = callManager.joinConferenceCall(
                                accountContext: self,
                                initialCall: EngineGroupCallDescription(
                                    id: call.id,
                                    accessHash: call.accessHash,
                                    title: nil,
                                    scheduleTimestamp: nil,
                                    subscribedToScheduled: false,
                                    isStream: false
                                ),
                                reference: call.reference,
                                beginWithVideo: isVideo,
                                invitePeerIds: [],
                                endCurrentIfAny: true,
                                unmuteByDefault: unmuteByDefault
                            )
                        })]), on: .root)
                    default:
                        let text: String
                        text = presentationData.strings.Call_VoiceChatInProgressConferenceMessage(current.compactDisplayTitle).string
                        strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: presentationData.strings.Call_CallInProgressTitle, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                            guard let self else {
                                return
                            }
                            let _ = callManager.joinConferenceCall(
                                accountContext: self,
                                initialCall: EngineGroupCallDescription(
                                    id: call.id,
                                    accessHash: call.accessHash,
                                    title: nil,
                                    scheduleTimestamp: nil,
                                    subscribedToScheduled: false,
                                    isStream: false
                                ),
                                reference: call.reference,
                                beginWithVideo: isVideo,
                                invitePeerIds: [],
                                endCurrentIfAny: true,
                                unmuteByDefault: unmuteByDefault
                            )
                        })]), on: .root)
                    }
                } else if case .peer = currentCallType {
                    let text: String
                    text = presentationData.strings.Call_AlertMoveToConference
                    strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: presentationData.strings.Call_CallInProgressTitle, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                        guard let self else {
                            return
                        }
                        let _ = callManager.joinConferenceCall(
                            accountContext: self,
                            initialCall: EngineGroupCallDescription(
                                id: call.id,
                                accessHash: call.accessHash,
                                title: nil,
                                scheduleTimestamp: nil,
                                subscribedToScheduled: false,
                                isStream: false
                            ),
                            reference: call.reference,
                            beginWithVideo: isVideo,
                            invitePeerIds: [],
                            endCurrentIfAny: true,
                            unmuteByDefault: unmuteByDefault
                        )
                    })]), on: .root)
                } else {
                    strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: presentationData.strings.Call_CallInProgressTitle, text: presentationData.strings.Call_ExternalCallInProgressMessage, actions: [TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                    })]), on: .root)
                }
            })
        }
    }
    
    public func requestCall(peerId: EnginePeer.Id, isVideo: Bool, completion: @escaping () -> Void) {
        guard let callResult = self.sharedContext.callManager?.requestCall(context: self, peerId: peerId, isVideo: isVideo, endCurrentIfAny: false) else {
            return
        }
        
        if case let .alreadyInProgress(currentCallType) = callResult {
            if case let .peer(currentPeerId) = currentCallType, currentPeerId == peerId {
                completion()
                self.sharedContext.navigateToCurrentCall()
            } else {
                let dataInput: Signal<(EnginePeer?, EnginePeer?), NoError>
                if case let .peer(currentPeerId) = currentCallType, let currentPeerId {
                    dataInput = self.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId),
                        TelegramEngine.EngineData.Item.Peer.Peer(id: currentPeerId)
                    )
                } else {
                    dataInput = self.engine.data.get(
                        TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
                    )
                    |> map { peer -> (EnginePeer?, EnginePeer?) in
                        return (peer, nil)
                    }
                }
                
                let _ = (dataInput
                |> deliverOnMainQueue).start(next: { [weak self] peer, current in
                    guard let strongSelf = self else {
                        return
                    }
                    guard let peer = peer else {
                        return
                    }
                    let presentationData = strongSelf.sharedContext.currentPresentationData.with { $0 }
                    if let current = current {
                        switch current {
                        case .channel, .legacyGroup:
                            let text: String
                            if case let .channel(channel) = current, case .broadcast = channel.info {
                                text = presentationData.strings.Call_LiveStreamInProgressCallMessage(current.compactDisplayTitle, peer.compactDisplayTitle).string
                            } else {
                                text = presentationData.strings.Call_VoiceChatInProgressCallMessage(current.compactDisplayTitle, peer.compactDisplayTitle).string
                            }
                            strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: presentationData.strings.Call_VoiceChatInProgressTitle, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                                guard let strongSelf = self else {
                                    return
                                }
                                let _ = strongSelf.sharedContext.callManager?.requestCall(context: strongSelf, peerId: peerId, isVideo: isVideo, endCurrentIfAny: true)
                                completion()
                            })]), on: .root)
                        default:
                            strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: presentationData.strings.Call_CallInProgressTitle, text: presentationData.strings.Call_CallInProgressMessage(current.compactDisplayTitle, peer.compactDisplayTitle).string, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {}), TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                                guard let strongSelf = self else {
                                    return
                                }
                                let _ = strongSelf.sharedContext.callManager?.requestCall(context: strongSelf, peerId: peerId, isVideo: isVideo, endCurrentIfAny: true)
                                completion()
                            })]), on: .root)
                        }
                    } else if let strongSelf = self {
                        strongSelf.sharedContext.mainWindow?.present(textAlertController(context: strongSelf, title: presentationData.strings.Call_CallInProgressTitle, text: presentationData.strings.Call_ExternalCallInProgressMessage, actions: [TextAlertAction(type: .genericAction, title: presentationData.strings.Common_OK, action: {
                        })]), on: .root)
                    }
                })
            }
        } else {
            completion()
        }
    }
    
    public func getAppConfigValue(_ key: String) -> Any? {
        if let data = self.currentAppConfiguration.with({ $0 }).data, let value = data[key] {
            return value
        }
        return nil
    }
}

private func chatLocationContext(holder: Atomic<ChatLocationContextHolder?>, account: Account, data: ChatReplyThreadMessage) -> ReplyThreadHistoryContext {
    let holder = holder.modify { current in
        if let current = current as? ChatLocationReplyContextHolderImpl {
            return current
        } else {
            return ChatLocationReplyContextHolderImpl(account: account, data: data)
        }
    } as! ChatLocationReplyContextHolderImpl
    return holder.context
}

private final class ChatLocationReplyContextHolderImpl: ChatLocationContextHolder {
    let context: ReplyThreadHistoryContext
    
    init(account: Account, data: ChatReplyThreadMessage) {
        self.context = ReplyThreadHistoryContext(account: account, peerId: data.peerId, data: data)
    }
}

func getAppConfiguration(engine: TelegramEngine) -> Signal<AppConfiguration, NoError> {
    return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: PreferencesKeys.appConfiguration))
    |> map { view -> AppConfiguration in
        let appConfiguration: AppConfiguration = view?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
        return appConfiguration
    }
    |> distinctUntilChanged
}

private func loadCountryCodes() -> [Country] {
    guard let filePath = getAppBundle().path(forResource: "PhoneCountries", ofType: "txt") else {
        return []
    }
    guard let stringData = try? Data(contentsOf: URL(fileURLWithPath: filePath)) else {
        return []
    }
    guard let data = String(data: stringData, encoding: .utf8) else {
        return []
    }
    
    let delimiter = ";"
    let endOfLine = "\n"
    
    var result: [Country] = []
//    var countriesByPrefix: [String: (Country, Country.CountryCode)] = [:]
    
    var currentLocation = data.startIndex
    
    let locale = Locale(identifier: "en-US")
    
    while true {
        guard let codeRange = data.range(of: delimiter, options: [], range: currentLocation ..< data.endIndex) else {
            break
        }
        
        let countryCode = String(data[currentLocation ..< codeRange.lowerBound])
        
        guard let idRange = data.range(of: delimiter, options: [], range: codeRange.upperBound ..< data.endIndex) else {
            break
        }
        
        let countryId = String(data[codeRange.upperBound ..< idRange.lowerBound])
        
        guard let patternRange = data.range(of: delimiter, options: [], range: idRange.upperBound ..< data.endIndex) else {
            break
        }
        
        let pattern = String(data[idRange.upperBound ..< patternRange.lowerBound])
        
        let maybeNameRange = data.range(of: endOfLine, options: [], range: patternRange.upperBound ..< data.endIndex)
        
        let countryName = locale.localizedString(forIdentifier: countryId) ?? ""
        if let _ = Int(countryCode) {
            let code = Country.CountryCode(code: countryCode, prefixes: [], patterns: !pattern.isEmpty ? [pattern] : [])
            let country = Country(id: countryId, name: countryName, localizedName: nil, countryCodes: [code], hidden: false)
            result.append(country)
//            countriesByPrefix["\(code.code)"] = (country, code)
        }
        
        if let maybeNameRange = maybeNameRange {
            currentLocation = maybeNameRange.upperBound
        } else {
            break
        }
    }
        
    return result
}

private func tonConnectFailureText(_ failure: TonConnectFailure, strings: PresentationStrings) -> String {
    switch failure {
    case .unavailable: return strings.Wallet_TonConnect_Error_Unavailable
    case .invalidLink: return strings.Wallet_TonConnect_Error_InvalidLink
    case .conflictingLink: return strings.Wallet_TonConnect_Error_ConflictingLink
    case .invalidManifest: return strings.Wallet_TonConnect_Error_InvalidManifest
    case .wrongNetwork: return strings.Wallet_TonConnect_Error_WrongNetwork
    case .bridgeUnavailable: return strings.Wallet_TonConnect_Error_BridgeUnavailable
    case .outcomeUnknown: return strings.Wallet_TonConnect_Error_OutcomeUnknown
    case .keyMismatch: return strings.Wallet_TonConnect_Error_KeyMismatch
    case .expired: return strings.Wallet_TonConnect_Error_Expired
    case .handledElsewhere: return strings.Wallet_TonConnect_Error_HandledElsewhere
    case .insufficientBalance: return strings.Wallet_TonConnect_Error_InsufficientBalance
    }
}

private extension AccountContextImpl {
    func dismissWalletTonConnectController() {
        let controller = self.walletTonConnectController
        self.walletTonConnectController = nil
        self.walletTonConnectPresentationId = nil
        self.walletTonConnectPresentationToken = nil
        self.walletTonConnectCompletion = nil
        self.walletTonConnectDecisionDisposable.set(nil)
        if let controller = controller as? WalletConnectScreen { controller.tonConnectClosed = nil }
        if let controller = controller as? WalletTransferScreen { controller.tonConnectClosed = nil }
        controller?.dismiss(animated: false)
    }

    func updateWalletTonConnectPresentation(_ state: WalletContext.TonConnectState) {
        let isWalletAvailable = WalletConfiguration.with(appConfiguration: self.currentAppConfiguration.with { $0 }).isAvailable
        self.walletTonConnectState = state
        guard state.presentationEnabled else {
            self.dismissWalletTonConnectController()
            self.walletTonConnectDiagnosticController?.dismiss()
            self.walletTonConnectDiagnosticController = nil
            self.walletTonConnectDiagnosticId = nil
            return
        }
        if self.walletTonConnectDiagnosticId != state.diagnostic?.id {
            self.walletTonConnectDiagnosticController?.dismiss()
            self.walletTonConnectDiagnosticController = nil
            self.walletTonConnectDiagnosticId = nil
        }
        if isWalletAvailable, let diagnostic = state.diagnostic, self.walletTonConnectDiagnosticId != diagnostic.id {
            self.walletTonConnectDiagnosticId = diagnostic.id
            let strings = self.sharedContext.currentPresentationData.with { $0 }.strings
            let actions: [TextAlertAction]
            if let requestId = diagnostic.requestId, let walletContext = self.walletContext {
                actions = [
                    TextAlertAction(type: .genericAction, title: strings.Common_Cancel, action: {
                        walletContext.closeTonConnectPresentation(id: requestId)
                    }),
                    TextAlertAction(type: .defaultAction, title: strings.Wallet_Retry, action: {
                        walletContext.retryTonConnectRequest(id: requestId)
                    })
                ]
            } else {
                let diagnosticId = diagnostic.id
                actions = [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: { [weak self] in
                    self?.walletContext?.dismissTonConnectDiagnostic(id: diagnosticId)
                })]
            }
            let controller = textAlertController(context: self, title: nil, text: tonConnectFailureText(diagnostic.failure, strings: strings),
                actions: actions, dismissOnOutsideTap: diagnostic.requestId == nil)
            self.walletTonConnectDiagnosticController = controller
            self.sharedContext.presentGlobalController(controller, nil)
        }
        guard let active = state.active, let walletContext = self.walletContext else {
            self.dismissWalletTonConnectController()
            return
        }
        if self.walletTonConnectPresentationId != nil && self.walletTonConnectPresentationId != active.id {
            self.dismissWalletTonConnectController()
        }
        guard isWalletAvailable || self.walletTonConnectPresentationId == active.id else {
            return
        }
        switch active.status {
        case .invalidated:
            self.dismissWalletTonConnectController()
            walletContext.closeTonConnectPresentation(id: active.id)
            return
        case let .completed(decision):
            if self.walletTonConnectCompletion != nil { return }
            self.dismissWalletTonConnectController()
            walletContext.closeTonConnectPresentation(id: active.id)
            self.returnFromWalletTonConnect(decision.returnTarget)
            return
        case .ready, .processing:
            break
        }
        if self.walletTonConnectDismissedId == active.id { return }
        if self.walletTonConnectPresentationId == active.id, let controller = self.walletTonConnectController {
            if let controller = controller as? WalletConnectScreen {
                switch active.content {
                case let .connect(request): controller.updateRequest(request)
                default: break
                }
            }
            controller.view.isUserInteractionEnabled = active.status != .processing
            return
        }
        guard let rootController = self.sharedContext.mainWindow?.viewController as? NavigationController else {
            return
        }
        let id = active.id
        let token = UUID()
        self.walletTonConnectPresentationId = id
        self.walletTonConnectPresentationToken = token
        self.walletTonConnectDismissedId = nil
        let cancelled: () -> Void = { [weak self] in
            guard let self, self.walletTonConnectPresentationToken == token else { return }
            self.walletTonConnectDismissedId = id
            self.walletTonConnectController = nil
            self.walletTonConnectPresentationId = nil
            self.walletTonConnectPresentationToken = nil
            self.walletTonConnectCompletion = nil
            self.walletTonConnectDecisionDisposable.set(nil)
            walletContext.rejectTonConnectRequest(id: id)
        }
        let confirm: (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void = { [weak self] completion in
            guard let self, self.walletTonConnectPresentationToken == token, self.walletTonConnectCompletion == nil else { return }
            self.walletTonConnectCompletion = completion
            self.walletTonConnectDecisionDisposable.set((walletContext.decideTonConnectRequest(id: id, approve: true)
            |> deliverOnMainQueue).start(next: { [weak self] decision in
                guard let self, self.walletTonConnectPresentationToken == token else { return }
                let callback = self.walletTonConnectCompletion
                self.walletTonConnectCompletion = nil
                if decision.failure != nil {
                    self.dismissWalletTonConnectController()
                    walletContext.closeTonConnectPresentation(id: id)
                } else {
                    callback?(.success(()))
                }
            }, error: { [weak self] error in
                guard let self, self.walletTonConnectPresentationToken == token else { return }
                let callback = self.walletTonConnectCompletion
                self.walletTonConnectCompletion = nil
                callback?(.failure(error))
            }))
        }
        let closed: () -> Void = { [weak self] in
            guard let self, self.walletTonConnectPresentationToken == token else { return }
            self.walletTonConnectController = nil
            self.walletTonConnectPresentationId = nil
            self.walletTonConnectPresentationToken = nil
            self.walletTonConnectCompletion = nil
            self.walletTonConnectDecisionDisposable.set(nil)
            if let current = self.walletTonConnectState?.active, current.id == id,
               case let .completed(decision) = current.status {
                walletContext.closeTonConnectPresentation(id: id)
                self.returnFromWalletTonConnect(decision.returnTarget)
            }
        }
        let controller: ViewController
        switch active.content {
        case let .connect(request):
            let screen = WalletConnectScreen(context: self, walletContext: walletContext, request: request, cancelled: cancelled, connect: confirm)
            screen.tonConnectClosed = closed
            controller = screen
        case let .operation(request):
            let screen = WalletTransferScreen(context: self, walletContext: walletContext, request: request, cancelled: cancelled, confirm: confirm)
            screen.tonConnectClosed = closed
            controller = screen
        case let .signData(data):
            let request = WalletContext.TonConnectOperationRequest(id: data.id, applicationName: data.applicationName,
                domain: data.domain, icon: data.icon, method: .signData, messages: [], feeNanograms: nil,
                validUntil: nil, relayerWillSubmit: false, needsWalletStateInit: false, warnings: [], actions: [], signData: data)
            let screen = WalletTransferScreen(context: self, walletContext: walletContext, request: request, cancelled: cancelled, confirm: confirm)
            screen.tonConnectClosed = closed
            controller = screen
        }
        self.walletTonConnectController = controller
        controller.view.isUserInteractionEnabled = active.status != .processing
        rootController.pushViewController(controller)
    }

    func returnFromWalletTonConnect(_ target: WalletContext.TonConnectReturn) {
        if case let .url(url) = target {
            self.sharedContext.openExternalUrl(context: self, urlContext: .external, url: url, forceExternal: true,
                presentationData: self.sharedContext.currentPresentationData.with { $0 }, navigationController: nil, dismissInput: {})
        }
    }
}
