import Foundation
import Postbox
import SwiftSignalKit
import MtProtoKit
internal import TelegramApi

final class AccountTaskManager {
    private final class Impl {
        private let queue: Queue
        private let accountId: AccountRecordId
        private let accountPeerId: PeerId
        private let stateManager: AccountStateManager
        private let accountManager: AccountManager<TelegramAccountManagerTypes>
        private let appVersion: String
        /// `AccountViewTracker.polledChannel`: the promo chats' polling.
        private let polledChannel: (PeerId) -> Signal<Void, NoError>
        private let mediaReferenceRevalidationContext: MediaReferenceRevalidationContext
        private let isMainApp: Bool
        private let testingEnvironment: Bool
        
        private var stateDisposable: Disposable?
        private let tasksDisposable = MetaDisposable()
        private let configurationDisposable = MetaDisposable()
        private let promoDisposable = MetaDisposable()
        /// The wait for the account's launch on the core path (`AccountStateManager.hasLaunched`), and what starts there:
        /// the Outbox's loops and the edit tasks (`outboxLoops`, `editTasks`).
        private let launchedDisposable = MetaDisposable()
        private let launchTasksDisposable = MetaDisposable()
        
        private let managedTopReactionsDisposable = MetaDisposable()
        
        private var isUpdating: Bool = false
        
        init(queue: Queue, accountId: AccountRecordId, accountPeerId: PeerId, stateManager: AccountStateManager, accountManager: AccountManager<TelegramAccountManagerTypes>,
             appVersion: String, polledChannel: @escaping (PeerId) -> Signal<Void, NoError>, mediaReferenceRevalidationContext: MediaReferenceRevalidationContext, isMainApp: Bool, testingEnvironment: Bool) {
            self.queue = queue
            self.accountId = accountId
            self.accountPeerId = accountPeerId
            self.stateManager = stateManager
            self.accountManager = accountManager
            self.appVersion = appVersion
            self.polledChannel = polledChannel
            self.mediaReferenceRevalidationContext = mediaReferenceRevalidationContext
            self.isMainApp = isMainApp
            self.testingEnvironment = testingEnvironment
            
            stateManager.isPremiumUpdated = { [weak self] in
                guard let self = self else {
                    return
                }
                if self.isMainApp && self.stateManager.usesLeanSyncCore {
                    // The core path's top reactions are the refresh machine's: due now, sent once no catch-up holds it.
                    self.stateManager.refreshDue(.topReactions)
                } else if !self.isUpdating {
                    self.managedTopReactionsDisposable.set(managedTopReactions(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                }
            }
            
            if isMainApp {
                // The refresh machine's executors (core path only; nothing on the old path).
                stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(
                    appConfigurationConfirmed: self.appConfigurationConfirmed(),
                    transcriptionModelsEnabled: !testingEnvironment,
                    chatThemesEnabled: !testingEnvironment,
                    accountManager: accountManager,
                    termsOfServiceUpdated: { [weak stateManager] update in
                        stateManager?.modifyTermsOfServiceUpdate { _ in
                            return update
                        }
                    },
                    appUpdateInfoUpdated: { [weak stateManager] info in
                        stateManager?.modifyAppUpdateInfo { _ in
                            return info
                        }
                    },
                    contactBirthdaysUpdated: { [weak stateManager] birthdays in
                        stateManager?.modifyContactBirthdays { _ in
                            return birthdays
                        }
                    }
                ))
                if stateManager.usesLeanSyncCore {
                    // From the account's launch, so that a user's edit stored before it or made during its catch-up goes
                    // out then (launch sync time, Parts 4c and 4d): an account the app never launches (a duplicate it
                    // drops) starts none, and what they feed comes after the core's launch, which holds the pulls.
                    self.launchedDisposable.set((stateManager.hasLaunched
                    |> filter { $0 }
                    |> take(1)
                    |> deliverOn(self.queue)).start(next: { [weak self] _ in
                        guard let self else {
                            return
                        }
                        let tasks = self.outboxLoops()
                        tasks.add(self.editTasks(refreshOnCore: true))
                        self.launchTasksDisposable.set(tasks)
                    }))
                }
            }
            
            self.stateDisposable = (stateManager.isUpdating
            |> filter { !$0 }
            |> take(1)
            |> deliverOn(self.queue)).start(next: { [weak self] value in
                guard let self = self else {
                    return
                }
                self.stateManagerUpdated(isUpdating: value)
            })
        }
        
        private func stateManagerUpdated(isUpdating: Bool) {
            self.isUpdating = isUpdating
            
            if isUpdating {
                self.tasksDisposable.set(nil)
                self.managedTopReactionsDisposable.set(nil)
            } else {
                let tasks = DisposableSet()
                
                if self.isMainApp {
                    // On the core path the pull syncs run on the refresh machine from the core's launch (launch sync
                    // time, Parts 4a and 4b; `SyncCoreRefreshEntry`): none of them starts here.
                    let refreshOnCore = self.stateManager.usesLeanSyncCore
                    // The edit tasks and the Outbox's loops: on the core path from the account's launch (`init` waits
                    // for it; launch sync time, Parts 4c and 4d), here otherwise.
                    if !refreshOnCore {
                        tasks.add(self.editTasks(refreshOnCore: false))
                        tasks.add(self.outboxLoops())
                    }
                    tasks.add(managedSynchronizeGroupMessageStats(network: self.stateManager.network, postbox: self.stateManager.postbox, stateManager: self.stateManager).start())
                    
                    tasks.add((self.stateManager.postbox.transaction { transaction -> Void in
                        reindexUnreadCountersIfNeeded(transaction: transaction)
                    }).start())
                    
                    if !refreshOnCore {
                        tasks.add(_internal_managedRecentlyUsedInlineBots(postbox: self.stateManager.postbox, network: self.stateManager.network, accountPeerId: self.stateManager.accountPeerId).start())
                    }
                    if refreshOnCore {
                        storeBundledStarsReactionFiles(postbox: self.stateManager.postbox)
                    } else {
                        tasks.add(managedSynchronizeAvailableReactions(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedSynchronizeAvailableMessageEffects(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    // The speech model list: production accounts only (a test-DC account gets an empty list).
                    if !self.testingEnvironment && !refreshOnCore {
                        tasks.add(managedSynchronizeTranscriptionModels(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedSynchronizeEmojiSearchCategories(postbox: self.stateManager.postbox, network: self.stateManager.network, kind: .emoji).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedSynchronizeEmojiSearchCategories(postbox: self.stateManager.postbox, network: self.stateManager.network, kind: .status).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedSynchronizeEmojiSearchCategories(postbox: self.stateManager.postbox, network: self.stateManager.network, kind: .avatar).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedSynchronizeEmojiSearchCategories(postbox: self.stateManager.postbox, network: self.stateManager.network, kind: .combinedChatStickers).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedSynchronizeAttachMenuBots(accountPeerId: self.accountPeerId, postbox: self.stateManager.postbox, network: self.stateManager.network, force: true).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedSynchronizeNotificationSoundList(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedCommunitiesState(postbox: self.stateManager.postbox, network: self.stateManager.network, accountPeerId: self.stateManager.accountPeerId).start())
                    }
                    tasks.add(managedCommunityChatListItemSummaries(postbox: self.stateManager.postbox, network: self.stateManager.network, accountPeerId: self.stateManager.accountPeerId).start())
                    if !refreshOnCore {
                        tasks.add(managedAnimatedEmojiUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedAnimatedEmojiAnimationsUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedGenericEmojiEffects(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedGreetingStickers(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedPremiumStickers(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedAllPremiumStickers(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedRecentStatusEmoji(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedFeaturedStatusEmoji(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedFeaturedChannelStatusEmoji(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedUniqueStarGifts(accountPeerId: self.accountPeerId, postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedProfilePhotoEmoji(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedGroupPhotoEmoji(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedBackgroundIconEmoji(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedRecentReactions(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedDefaultTagReactions(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(_internal_loadedStickerPack(postbox: self.stateManager.postbox, network: self.stateManager.network, reference: .iconStatusEmoji, forceActualized: true).start())
                    }
                    if !refreshOnCore {
                        tasks.add(_internal_loadedStickerPack(postbox: self.stateManager.postbox, network: self.stateManager.network, reference: .iconChannelStatusEmoji, forceActualized: true).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedDisabledChannelStatusIconEmoji(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(_internal_loadedStickerPack(postbox: self.stateManager.postbox, network: self.stateManager.network, reference: .iconTopicEmoji, forceActualized: true).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedPeerColorUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedStarGiftsUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network, accountPeerId: self.stateManager.accountPeerId).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedSavedMusicIdsUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network, accountPeerId: self.stateManager.accountPeerId).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedEmojiGameUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedSynchronizeCloudAITextStyles(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    
                    if !refreshOnCore {
                        self.managedTopReactionsDisposable.set(managedTopReactions(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    
                    //tasks.add(managedVoipConfigurationUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    self.reloadAppConfiguration()
                    if refreshOnCore {
                        // The promo data is the refresh machine's (on `updateConfig` too, where the host receives it); here
                        // its chats are kept polled, and a proxy change makes it due.
                        self.promoDisposable.set(managedPromoChannelPolling(postbox: self.stateManager.postbox, polledChannel: self.polledChannel).start())
                        let stateManager = self.stateManager
                        let isFirstProxy = Atomic<Bool>(value: true)
                        tasks.add((self.stateManager.network.contextProxyId
                        |> distinctUntilChanged).start(next: { _ in
                            if !isFirstProxy.swap(false) {
                                stateManager.refreshDue(.promoData)
                            }
                        }))
                    }
                    if !refreshOnCore {
                        tasks.add(managedPremiumPromoConfigurationUpdates(accountPeerId: self.accountPeerId, postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedAutodownloadSettingsUpdates(accountManager: self.accountManager, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedWebBrowserSettingsUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedTermsOfServiceUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedAppUpdateInfo(network: self.stateManager.network, stateManager: self.stateManager).start())
                    }
                    tasks.add(managedNotificationSettingsBehaviors(postbox: self.stateManager.postbox).start())
                    if !refreshOnCore {
                        tasks.add(managedThemesUpdates(accountManager: self.accountManager, postbox: self.stateManager.postbox, network: self.stateManager.network).start())
                    }
                    if !refreshOnCore {
                        tasks.add(managedContactBirthdays(stateManager: self.stateManager).start())
                    }
                    
                    if !self.testingEnvironment && !refreshOnCore {
                        tasks.add(managedChatThemesUpdates(accountManager: self.accountManager, network: self.stateManager.network).start())
                    }
                }
                
                self.tasksDisposable.set(tasks)
            }
        }
        
        /// The tasks that push the user's edits, or feed them to the core: chats' and threads' reads (the read state's
        /// machine, which also validates), the global notification settings (fetched by the refresh machine on the core
        /// path, `refreshOnCore`), consumed mentions, reactions and poll votes, the three read-alls, pending reactions and
        /// star reactions, paid and scheduled messages, chats' notification settings. The old path starts them at the
        /// first idle; on the core path the main app starts them at the account's launch (launch sync time, Part 4d).
        private func editTasks(refreshOnCore: Bool) -> DisposableSet {
            let tasks = DisposableSet()
            let postbox = self.stateManager.postbox
            let network = self.stateManager.network
            let stateManager = self.stateManager
            tasks.add(managedSynchronizePeerReadStates(network: network, postbox: postbox, stateManager: stateManager).start())
            tasks.add(managedThreadReadPushes(postbox: postbox, network: network, stateManager: stateManager).start())
            // On the core path the refresh machine fetches them; the loop pushes the user's edits.
            tasks.add(managedGlobalNotificationSettings(postbox: postbox, network: network, fetches: !refreshOnCore).start())
            tasks.add(managedConsumePersonalMessagesActions(postbox: postbox, network: network, stateManager: stateManager).start())
            tasks.add(managedReadReactionOrPollVoteActions(postbox: postbox, network: network, stateManager: stateManager).start())
            tasks.add(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: postbox, network: network, stateManager: stateManager).start())
            tasks.add(managedSynchronizeMarkAllUnseenReactionsOperations(postbox: postbox, network: network, stateManager: stateManager).start())
            tasks.add(managedSynchronizeMarkAllUnseenPollVotesOperations(postbox: postbox, network: network, stateManager: stateManager).start())
            tasks.add(managedApplyPendingMessageReactionsActions(postbox: postbox, network: network, stateManager: stateManager).start())
            tasks.add(managedApplyPendingMessageStarsReactionsActions(postbox: postbox, network: network, stateManager: stateManager).start())
            tasks.add(managedApplyPendingPaidMessageActions(postbox: postbox, network: network, stateManager: stateManager).start())
            tasks.add(managedApplyPendingScheduledMessagesActions(postbox: postbox, network: network, stateManager: stateManager).start())
            tasks.add(managedPendingPeerNotificationSettings(postbox: postbox, network: network).start())
            return tasks
        }
        
        /// The Outbox's operation-log loops (pins, grouped peers, sticker lists, consumed contents, emoji keywords, folders,
        /// localization, the app log). The old path starts them at the first idle; on the core path the main app starts
        /// them at the account's launch (launch sync time, Parts 4c and 4d), where the priority hold keeps the pulls while
        /// the launch's catch-up runs and an edit goes out.
        private func outboxLoops() -> DisposableSet {
            let loops = DisposableSet()
            loops.add(managedSynchronizePinnedChatsOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, accountPeerId: self.stateManager.accountPeerId, stateManager: self.stateManager, tag: OperationLogTags.SynchronizePinnedChats).start())
            loops.add(managedSynchronizePinnedChatsOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, accountPeerId: self.stateManager.accountPeerId, stateManager: self.stateManager, tag: OperationLogTags.SynchronizePinnedSavedChats).start())
            loops.add(managedSynchronizeGroupedPeersOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager).start())
            loops.add(managedSynchronizeInstalledStickerPacksOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager, namespace: .stickers).start())
            loops.add(managedSynchronizeInstalledStickerPacksOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager, namespace: .masks).start())
            loops.add(managedSynchronizeInstalledStickerPacksOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager, namespace: .emoji).start())
            loops.add(managedSynchronizeMarkFeaturedStickerPacksAsSeenOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager).start())
            loops.add(managedSynchronizeRecentlyUsedMediaOperations(accountPeerId: self.accountPeerId, postbox: self.stateManager.postbox, network: self.stateManager.network, category: .stickers, revalidationContext: self.mediaReferenceRevalidationContext, stateManager: self.stateManager).start())
            loops.add(managedSynchronizeSavedGifsOperations(accountPeerId: self.accountPeerId, postbox: self.stateManager.postbox, network: self.stateManager.network, revalidationContext: self.mediaReferenceRevalidationContext, stateManager: self.stateManager).start())
            loops.add(managedSynchronizeSavedStickersOperations(accountPeerId: self.accountPeerId, postbox: self.stateManager.postbox, network: self.stateManager.network, revalidationContext: self.mediaReferenceRevalidationContext, stateManager: self.stateManager).start())
            loops.add(managedSynchronizeConsumeMessageContentOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager).start())
            loops.add(managedSynchronizeEmojiKeywordsOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager).start())
            loops.add(managedChatListFilters(postbox: self.stateManager.postbox, network: self.stateManager.network, accountPeerId: self.stateManager.accountPeerId, stateManager: self.stateManager).start())
            loops.add(managedLocalizationUpdatesOperations(accountManager: self.accountManager, postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager).start())
            loops.add(managedSynchronizeAppLogEventsOperations(postbox: self.stateManager.postbox, network: self.stateManager.network, stateManager: self.stateManager).start())
            return loops
        }
        
        deinit {
            self.launchedDisposable.dispose()
            self.launchTasksDisposable.dispose()
            self.stateDisposable?.dispose()
            self.tasksDisposable.dispose()
            self.configurationDisposable.dispose()
            self.managedTopReactionsDisposable.dispose()
            self.promoDisposable.dispose()
        }
        
        /// The app configuration's loop and the promo loop, at the first idle and again on `updateConfig`. On the core
        /// path in the main app both are the refresh machine's (`updateConfig` makes them due where the host receives it,
        /// `syncCoreRefreshTriggers`), and nothing restarts here.
        func reloadAppConfiguration() {
            if self.stateManager.usesLeanSyncCore && self.isMainApp {
                return
            }
            self.configurationDisposable.set(managedAppConfigurationUpdates(postbox: self.stateManager.postbox, network: self.stateManager.network, confirmed: self.appConfigurationConfirmed()).start())
            self.promoDisposable.set(managedPromoInfoUpdates(accountPeerId: self.accountPeerId, postbox: self.stateManager.postbox, network: self.stateManager.network, polledChannel: self.polledChannel).start())
        }

        /// What an app configuration the server confirmed records for the main app (not on a test DC): the server keys
        /// every account shares.
        func appConfigurationConfirmed() -> ((AppConfiguration) -> Signal<Void, NoError>)? {
            var confirmed: ((AppConfiguration) -> Signal<Void, NoError>)?
            if self.isMainApp && !self.testingEnvironment {
                // What the server said goes into the state every account shares, true and false: a login
                // and an account without a configuration yet decide their engine from it.
                let accountManager = self.accountManager
                let accountId = self.accountId
                let appVersion = self.appVersion
                confirmed = { configuration in
                    // The Lean sync core's key, true and false, for a store of this account (or a login) that opens
                    // without a configuration (`LeanSyncCoreServerKeys`).
                    // The proved history index's killswitch, set or not, latched for the next launch's Postbox open
                    // (`ProvedHistoryIndexKillswitch`); the proved history writes' likewise (`ProvedHistoryWritesSwitch.swift`).
                    let serverKeys = updateLeanSyncCoreServerKey(accountManager: accountManager, accountId: accountId, variant: leanSyncCoreKeyVariant(appConfiguration: configuration))
                    |> then(updateProvedHistoryIndexKillswitch(accountManager: accountManager, accountId: accountId, appConfiguration: configuration))
                    |> then(updateProvedHistoryWritesKillswitch(accountManager: accountManager, accountId: accountId, appConfiguration: configuration))
                    guard let rustDisabled = networkEngineServerFlag(appConfiguration: configuration) else {
                        return serverKeys
                    }
                    return serverKeys
                    |> then(updateNetworkEngineServerFlag(accountManager: accountManager, accountId: accountId, rustDisabled: rustDisabled, appVersion: appVersion))
                }
            }
            return confirmed
        }
    }
    
    private let queue: Queue
    private let impl: QueueLocalObject<Impl>
    
    init(accountId: AccountRecordId, stateManager: AccountStateManager, accountManager: AccountManager<TelegramAccountManagerTypes>,
         appVersion: String, polledChannel: @escaping (PeerId) -> Signal<Void, NoError>, mediaReferenceRevalidationContext: MediaReferenceRevalidationContext, isMainApp: Bool, testingEnvironment: Bool) {
        let queue = Account.sharedQueue
        self.queue = queue
        self.impl = QueueLocalObject(queue: queue, generate: {
            return Impl(queue: queue, accountId: accountId, accountPeerId: stateManager.accountPeerId, stateManager: stateManager, accountManager: accountManager, appVersion: appVersion, polledChannel: polledChannel, mediaReferenceRevalidationContext: mediaReferenceRevalidationContext, isMainApp: isMainApp, testingEnvironment: testingEnvironment)
        })
    }
    
    /// `updateConfig` arrived: the app configuration and the promo data are asked for again; on the core path in the main
    /// app nothing restarts here (the host makes both refresh entries due where it receives the update).
    func reloadAppConfiguration() {
        self.impl.with { impl in
            impl.reloadAppConfiguration()
        }
    }
}
