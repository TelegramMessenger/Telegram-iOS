#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedKey(_ key: ValueBoxKey) -> String {
    linkedHex(Data(bytes: key.memory, count: key.length))
}

private func linkedMessageNamespaces() -> [[Int32]] {
    let single: [Int32] = [
        Namespaces.Message.Cloud, Namespaces.Message.Local, Namespaces.Message.SecretIncoming,
        Namespaces.Message.ScheduledCloud, Namespaces.Message.ScheduledLocal, Namespaces.Message.QuickReplyCloud,
        Namespaces.Message.QuickReplyLocal, Namespaces.Message.EphemeralLocal, Namespaces.Message.EphemeralAnchored,
        Namespaces.Message.WelcomeMessageCloud, Namespaces.Message.WelcomeMessageLocal
    ]
    return [
        single,
        Namespaces.Message.allScheduled.sorted(),
        Namespaces.Message.allQuickReply.sorted(),
        Namespaces.Message.allEphemeral.sorted(),
        Namespaces.Message.allWelcomeMessages.sorted(),
        Namespaces.Message.allNonRegular.sorted(),
        Namespaces.Message.allLocal
    ]
}

private func linkedMediaNamespaces() -> [Int32] {
    [
        Namespaces.Media.CloudImage, Namespaces.Media.CloudAudio, Namespaces.Media.CloudContact,
        Namespaces.Media.CloudMap, Namespaces.Media.CloudFile, Namespaces.Media.CloudWebpage,
        Namespaces.Media.LocalImage, Namespaces.Media.LocalFile, Namespaces.Media.CloudSecretImage,
        Namespaces.Media.CloudSecretFile, Namespaces.Media.CloudGame, Namespaces.Media.CloudInvoice,
        Namespaces.Media.LocalWebpage, Namespaces.Media.LocalPoll, Namespaces.Media.CloudPoll
    ]
}

private func linkedItemCollections() -> [Int32] {
    [
        Namespaces.ItemCollection.CloudStickerPacks, Namespaces.ItemCollection.CloudMaskPacks,
        Namespaces.ItemCollection.EmojiKeywords, Namespaces.ItemCollection.CloudAnimatedEmoji,
        Namespaces.ItemCollection.CloudDice, Namespaces.ItemCollection.CloudAnimatedEmojiAnimations,
        Namespaces.ItemCollection.CloudAnimatedEmojiReactions, Namespaces.ItemCollection.CloudPremiumGifts,
        Namespaces.ItemCollection.CloudEmojiPacks, Namespaces.ItemCollection.CloudEmojiGenericAnimations,
        Namespaces.ItemCollection.CloudIconStatusEmoji, Namespaces.ItemCollection.CloudIconTopicEmoji,
        Namespaces.ItemCollection.CloudIconChannelStatusEmoji, Namespaces.ItemCollection.CloudTonGifts
    ]
}

private func linkedOrderedLists() -> [Int32] {
    [
        Namespaces.OrderedItemList.CloudRecentStickers, Namespaces.OrderedItemList.CloudRecentGifs,
        Namespaces.OrderedItemList.RecentlySearchedPeerIds, Namespaces.OrderedItemList.CloudRecentInlineBots,
        Namespaces.OrderedItemList.CloudFeaturedStickerPacks, Namespaces.OrderedItemList.CloudArchivedStickerPacks,
        Namespaces.OrderedItemList.CloudWallpapers, Namespaces.OrderedItemList.CloudSavedStickers,
        Namespaces.OrderedItemList.RecentlyUsedHashtags, Namespaces.OrderedItemList.CloudThemes,
        Namespaces.OrderedItemList.CloudGreetingStickers, Namespaces.OrderedItemList.RecentDownloads,
        Namespaces.OrderedItemList.PremiumStickers, Namespaces.OrderedItemList.CloudPremiumStickers,
        Namespaces.OrderedItemList.LocalRecentEmoji, Namespaces.OrderedItemList.CloudFeaturedEmojiPacks,
        Namespaces.OrderedItemList.CloudAllPremiumStickers, Namespaces.OrderedItemList.CloudRecentStatusEmoji,
        Namespaces.OrderedItemList.CloudFeaturedStatusEmoji, Namespaces.OrderedItemList.CloudRecentReactions,
        Namespaces.OrderedItemList.CloudTopReactions, Namespaces.OrderedItemList.CloudEmojiCategories,
        Namespaces.OrderedItemList.CloudEmojiStatusCategories, Namespaces.OrderedItemList.CloudFeaturedProfilePhotoEmoji,
        Namespaces.OrderedItemList.CloudFeaturedGroupPhotoEmoji, Namespaces.OrderedItemList.NewSessionReviews,
        Namespaces.OrderedItemList.CloudFeaturedBackgroundIconEmoji, Namespaces.OrderedItemList.CloudFeaturedChannelStatusEmoji,
        Namespaces.OrderedItemList.CloudDisabledChannelStatusEmoji, Namespaces.OrderedItemList.CloudDefaultTagReactions,
        Namespaces.OrderedItemList.CloudUniqueStarGifts, Namespaces.OrderedItemList.NewBotConnectionReviews
    ]
}

private func linkedCachedCollections() -> [Int8] {
    typealias C = Namespaces.CachedItemCollection
    return [
        C.resolvedByNamePeers, C.cachedTwoStepToken, C.cachedStickerPacks, C.cachedAvailableLocalizations,
        C.cachedSentMediaReferences, C.cachedStickerQueryResults, C.cachedSecureIdConfiguration,
        C.cachedWallpapersConfiguration, C.cachedThemesConfiguration, C.cachedPollResults, C.cachedContextResults,
        C.proximityNotificationStoredState, C.cachedGroupCallDisplayAsPeers, C.cachedAdMessageStates,
        C.cachedPeerInvitationImporters, C.cachedPeerExportedInvitations, C.cachedSendAsPeers, C.availableReactions,
        C.resolvedByPhonePeers, C.notificationSoundList, C.attachMenuBots, C.featuredStickersConfiguration,
        C.emojiSearchCategories, C.cachedEmojiQueryResults, C.cachedPeerStoryListHeads, C.displayedStoryNotifications,
        C.storySendAsPeerIds, C.cachedChannelBoosts, C.displayedMessageNotifications, C.recommendedChannels,
        C.peerColorOptions, C.savedMessageTags, C.applicationIcons, C.availableMessageEffects,
        C.cachedStarsRevenueStats, C.cachedRevenueStats, C.recommendedApps, C.starsReactionDefaultToPrivate,
        C.cachedPremiumGiftCodeOptions, C.cachedProfileGifts, C.recommendedBots, C.channelsForPublicReaction,
        C.cachedGroupsInCommon, C.groupCallPersistentSettings, C.cachedProfileGiftsCollections,
        C.cachedProfileSavedMusic, C.cachedChatThemes, C.cachedLiveStorySendAsPeers, C.cachedGiftUpgradesAttributes,
        C.cachedCloudAITextStyles, C.cachedCommunityPeerLinkRequests, C.richTextComposerDrafts, C.cachedCurrencyRates,
        C.cachedExistingWaltBalance, C.notificationRequestMessageIds, C.cachedWalletUserAddresses, C.feed,
        C.shareThemeBackdrops, C.cachedUniqueStarGifts, C.cachedAgent, C.transcriptionModels
    ]
}

private func linkedTags() -> [String: Any] {
    let message: [MessageTags] = [.photoOrVideo, .file, .music, .webPage, .voiceOrInstantVideo, .liveLocation, .gif, .photo, .video, .pinned, .voice, .roundVideo, .polls, .all]
    let global: [GlobalMessageTags] = [.Calls, .MissedCalls, .all]
    let local: [LocalMessageTags] = [.OutgoingLiveLocation, .OutgoingDeliveredToServer, .DeferredCloudId]
    let actions: [PendingMessageActionType] = [.consumeUnseenPersonalMessage, .updateReaction, .sendScheduledMessageImmediately, .readReactionOrPollVote, .sendStarsReaction, .sendPostponedPaidMessage, .walletTransfer]
    let counters: [PeerSummaryCounterTags] = [.contact, .nonContact, .group, .bot, .channel, .all]
    let legacy: [LegacyPeerSummaryCounterTags] = [.regularChatsAndPrivateGroups, .publicGroups, .channels]
    let operations: [PeerOperationLogTag] = [
        OperationLogTags.SecretOutgoing, OperationLogTags.SecretIncomingEncrypted, OperationLogTags.SecretIncomingDecrypted,
        OperationLogTags.CloudChatRemoveMessages, OperationLogTags.SynchronizePinnedCloudChats, OperationLogTags.AutoremoveMessages,
        OperationLogTags.SynchronizePinnedChats, OperationLogTags.SynchronizeConsumeMessageContents,
        OperationLogTags.SynchronizeInstalledStickerPacks, OperationLogTags.SynchronizeInstalledMasks,
        OperationLogTags.SynchronizeMarkFeaturedStickerPacksAsSeen, OperationLogTags.SynchronizeChatInputStates,
        OperationLogTags.SynchronizeSavedGifs, OperationLogTags.SynchronizeLocalizationUpdates,
        OperationLogTags.SynchronizeSavedStickers, OperationLogTags.SynchronizeGroupedPeers,
        OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages, OperationLogTags.SynchronizeRecentlyUsedStickers,
        OperationLogTags.SynchronizeAppLogEvents, OperationLogTags.SynchronizeEmojiKeywords,
        OperationLogTags.SynchronizeChatListFilters, OperationLogTags.SynchronizeMarkAllUnseenReactions,
        OperationLogTags.SynchronizeInstalledEmoji, OperationLogTags.SynchronizeAutosaveItems,
        OperationLogTags.SynchronizeViewStories, OperationLogTags.SynchronizePeerStories,
        OperationLogTags.SynchronizePinnedSavedChats, OperationLogTags.SynchronizeMarkAllUnseenPollVotes
    ]
    return [
        "message": message.map { $0.rawValue },
        "global": global.map { $0.rawValue },
        "local": local.map { $0.rawValue },
        "actions": actions.map { $0.rawValue },
        "counters": counters.map { $0.rawValue },
        "legacy": legacy.map { $0.rawValue },
        "operations": linkedDump(operations),
        "holes": peerIdNamespacesWithInitialCloudMessageHoles.map { linkedDump($0) },
        "peers": linkedDump([Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel, Namespaces.Peer.SecretChat, Namespaces.Peer.Empty]),
        "archive": linkedDump(Namespaces.PeerGroup.archive),
        "contacts": linkedKey(Namespaces.UnorderedItemList.synchronizedDeviceContacts.value)
    ]
}

private func linkedPreferences(_ peerId: PeerId, _ threadId: Int64?) -> [String: Any] {
    typealias P = PreferencesKeys
    let keys: [ValueBoxKey] = [
        P.globalNotifications, P.unreadCounterTagsState, P.suggestedLocalization, P.limitsConfiguration,
        P.contentPrivacySettings, P.networkSettings, P.remoteStorageConfiguration, P.voipConfiguration,
        P.appChangelogState, P.localizationListState, P.appConfiguration, P.searchBotsConfiguration,
        P.contactsSettings, P.secretChatSettings, P.contentSettings, P.webBrowserSettings, P.communitiesState,
        P.pendingForumThreadInfos, P.pendingThreadReads, P.pendingSyncReferences, P.chatListFilters,
        P.chatListFiltersFeaturedState, P.reactionSettings, P.premiumPromo, P.globalMessageAutoremoveTimeoutSettings,
        P.accountSpecificCacheStorageSettings, P.linksConfiguration, P.chatListFilterUpdates, P.globalPrivacySettings,
        P.storiesConfiguration, P.audioTranscriptionTrialState, P.displaySavedChatsAsTopics(), P.shortcutMessages(),
        P.timezoneList(), P.botBiometricsStatePrefix(), P.businessLinks(), P.starGifts(), P.globalPostSearchState(),
        P.savedMusicIds(), P.emojiGameInfo(), P.stateSyncDebugSettings, P.pendingEphemeralSendPeers, P.simBindState,
        P.simBindLineage, P.simBindDiagnostics
    ]
    let peerKeys: [ValueBoxKey] = [
        P.botBiometricsState(peerId: peerId), P.botStorageState(peerId: peerId),
        P.persistentChatInterfaceData(peerId: peerId), P.aiComposeChatStyle(peerId: peerId),
        P.didCacheSavedMessageTags(threadId: threadId)
    ]
    let partial = [P.secureBotStorageState(), P.serverSuggestionInfo()]
    return [
        "plain": keys.map(linkedKey),
        "peer": peerKeys.map(linkedKey),
        "partial": partial.map { [$0.length, String(linkedKey($0).prefix(8))] as [Any] }
    ]
}

private func linkedSharedKeys() -> [String] {
    typealias S = SharedDataKeys
    return [
        S.loggingSettings, S.cacheStorageSettings, S.localizationSettings, S.proxySettings, S.autodownloadSettings,
        S.themeSettings, S.countriesList, S.wallapersState, S.chatThemes, S.deviceContacts, S.leanSyncCoreSettings,
        S.leanSyncCoreServerKeys, S.provedHistoryIndexSettings, S.provedHistoryIndexKillswitch,
        S.provedHistoryWritesSettings, S.provedHistoryWritesKillswitch
    ].map(linkedKey)
}

func observeLinkedCodecNamespaces(_ input: [String: Any]) throws -> Any {
    if let raw = input["legacy"] as? [NSNumber] {
        return raw.map { value in LegacyPeerSummaryCounterTags(rawValue: value.int32Value).map { $0.rawValue } }
    }
    if let hex = input["biometricsKey"] as? String {
        let data = linkedData(hex)
        let key = ValueBoxKey(length: data.count)
        data.withUnsafeBytes { bytes in
            key.memory.copyMemory(from: bytes.baseAddress!, byteCount: data.count)
        }
        return linkedDump(PreferencesKeys.extractBotBiometricsStatePeerId(key: key) as Any)
    }
    let peerId = PeerId((input["peer"] as! NSNumber).int64Value)
    let number = (input["number"] as! NSNumber).int32Value
    return [
        "messages": linkedMessageNamespaces(),
        "media": linkedMediaNamespaces(),
        "itemCollections": linkedItemCollections(),
        "orderedLists": linkedOrderedLists(),
        "cached": linkedCachedCollections().map { Int($0) },
        "tags": linkedTags(),
        "preferences": linkedPreferences(peerId, (input["thread"] as? NSNumber)?.int64Value),
        "shared": linkedSharedKeys(),
        "application": [
            linkedKey(applicationSpecificPreferencesKey(number)),
            linkedKey(applicationSpecificSharedDataKey(number)),
            "\(applicationSpecificItemCacheCollectionId(Int8(number)))",
            "\(applicationSpecificOrderedItemListCollectionId(number))"
        ]
    ] as [String: Any]
}
#endif
