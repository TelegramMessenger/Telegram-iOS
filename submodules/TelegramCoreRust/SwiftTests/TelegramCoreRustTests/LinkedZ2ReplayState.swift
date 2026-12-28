#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z2RSData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

private func z2RSParse<T>(_ value: Any?) throws -> T {
    let parsed = Api.parse(TelegramApi.Buffer(data: z2RSData(value as! String)))
    guard let typed = parsed as? T else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return typed
}

private func z2RSTempDir(_ prefix: String) -> URL {
    let root = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return root.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func z2RSInitialState(_ transaction: Transaction, peerIds: Set<PeerId> = Set(), requireLocal: Set<PeerId> = Set()) -> AccountMutableState {
    initialStateWithPeerIds(transaction, peerIds: peerIds, activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: requireLocal, locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
}

func observeLinkedZ2ReplayState(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["case"] as! String
    var output: [String: Any] = [:]
    try host.withAccount { account, engine in
        let accountPeerId = account.peerId
        let dir = z2RSTempDir("z2-replay-state")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }

        switch kind {
        case "prepass_and_carried_tops":
            let apiStory: Api.StoryItem = try z2RSParse(input["story"])
            let apiDeletedStory: Api.StoryItem = try z2RSParse(input["deletedStory"])
            let u200 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(200))
            let c400 = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(400))
            let storyId = StoryId(peerId: u200, id: 7)

            let res = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                let storedStory = Stories.StoredItem(apiStoryItem: apiStory, peerId: u200, transaction: transaction)!
                transaction.setStoryItems(peerId: u200, items: [StoryItemsTableEntry(value: CodableEntry(storedStory)!, id: 7, expirationTimestamp: Int32.max, isCloseFriends: false, isLiveStream: false)])
                _ = transaction.addMessages([
                    StoreMessage(id: MessageId(peerId: u200, namespace: Namespaces.Message.ScheduledCloud, id: 12), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1500, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: u200, text: "sched", attributes: [], media: [])
                ], location: .UpperHistoryBlock)

                var mutable = z2RSInitialState(transaction)
                mutable.addPreCachedStory(id: storyId, story: apiDeletedStory)
                mutable.setNeedsHoleFromPreviousState(peerId: u200, namespace: Namespaces.Message.ScheduledCloud)
                let autoMsg = StoreMessage(id: MessageId(peerId: u200, namespace: Namespaces.Message.Cloud, id: 30), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1510, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: u200, text: "auto", attributes: [NotificationInfoMessageAttribute(flags: [.automaticMessage])], media: [])
                let carriedOutMsg = StoreMessage(id: MessageId(peerId: c400, namespace: Namespaces.Message.Cloud, id: 50), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1520, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountPeerId, text: "out-top", attributes: [], media: [])
                let uniqueMsg = StoreMessage(peerId: c400, namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: 9999, groupingKey: nil, threadId: nil, timestamp: 1521, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: accountPeerId, text: "local-uniq", attributes: [], media: [])
                mutable.addMessages([autoMsg], location: .InOrder)
                mutable.addMessages([uniqueMsg, carriedOutMsg], location: .UpperHistoryBlock)
                mutable.readInbox(MessageId(peerId: u200, namespace: Namespaces.Message.ScheduledCloud, id: 5))
                mutable.resetIncomingReadState(groupId: .root, peerId: u200, namespace: Namespaces.Message.ScheduledCloud, maxIncomingReadId: 5, count: 0, pts: 10)
                mutable.resetReadState(u200, namespace: Namespaces.Message.ScheduledCloud, maxIncomingReadId: 5, maxOutgoingReadId: 5, maxKnownId: 5, count: 0, markedUnread: nil)
                mutable.readInbox(MessageId(peerId: u200, namespace: Namespaces.Message.Cloud, id: 20))
                mutable.readInbox(MessageId(peerId: u200, namespace: Namespaces.Message.Cloud, id: 10))

                var finalState = AccountFinalState(state: mutable, shouldPoll: false, incomplete: false, discard: false)
                finalState.storedChannelTops[c400] = MessageIndex(id: MessageId(peerId: c400, namespace: Namespaces.Message.Cloud, id: 50), timestamp: 1520)

                let incomingCarried = newIncomingCarriedTops(transaction: transaction, finalState: finalState)
                let rechecked = finalStateRecheckingCarriedTops(transaction: transaction, finalState: finalState, sentAt: FetchedAnswerAge.now())
                let prepass = ReplayPrepass.prepare(transaction: transaction, finalState: rechecked)
                let activeStoryCount = transaction.getStoryItems(peerId: u200).count
                let storedStoryEmpty = transaction.getStory(id: storyId)?.data.isEmpty ?? false
                return [
                    "incomingCarriedCount": incomingCarried.count,
                    "recheckedTopsCount": rechecked.storedChannelTops.count,
                    "activeStoryCount": activeStoryCount,
                    "storedStoryEmpty": storedStoryEmpty,
                    "holeIds": prepass.holesFromPreviousStateMessageIds.map { "\($0.namespace)/\($0.id)" },
                    "activityCount": prepass.peerActivityTimestamps.count,
                    "readMark": prepass.readInboxCloudMessageIds[u200] ?? -1,
                ]
            })
            output = res

        case "chatlist_filters_and_inclusion":
            let channelApi: Api.Chat = try z2RSParse(input["channel"])
            let leftGroupApi: Api.Chat = try z2RSParse(input["leftGroup"])
            let filter3Api: Api.DialogFilter = try z2RSParse(input["filter3"])
            let filter3UpdatedApi: Api.DialogFilter = try z2RSParse(input["filter3Updated"])
            let filter4Api: Api.DialogFilter = try z2RSParse(input["filter4"])
            let filter2Api: Api.DialogFilter = try z2RSParse(input["filter2"])
            let c400 = channelApi.peerId
            let g302 = leftGroupApi.peerId

            let res = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: [channelApi, leftGroupApi], users: []))
                transaction.updatePeerChatListInclusion(c400, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 500))
                transaction.updatePeerChatListInclusion(g302, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 100))

                _ = updateChatListFiltersState(transaction: transaction, { _ in
                    var next = ChatListFiltersState.default
                    next.filters = [ChatListFilter(apiFilter: filter2Api)]
                    next.remoteFilters = [ChatListFilter(apiFilter: filter3Api), ChatListFilter(apiFilter: filter4Api), ChatListFilter(apiFilter: filter2Api)]
                    return next
                })
                var m1 = z2RSInitialState(transaction)
                m1.restoreChatListMinTimestamp(peerId: c400)
                m1.updatePeerChatInclusion(peerId: g302, groupId: .root, changedGroup: false)
                m1.addOperation(.UpdateChatListFilterOrder(order: [2]))
                let f1 = AccountFinalState(state: m1, shouldPoll: false, incomplete: false, discard: false)
                _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: f1, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)

                let orderedIds = (transaction.getPreferencesEntry(key: PreferencesKeys.chatListFilters)?.get(ChatListFiltersState.self)?.remoteFilters ?? []).map { $0.id }

                _ = updateChatListFiltersState(transaction: transaction, { _ in
                    var next = ChatListFiltersState.default
                    next.filters = [ChatListFilter(apiFilter: filter2Api), ChatListFilter(apiFilter: filter3Api), ChatListFilter(apiFilter: filter4Api)]
                    next.remoteFilters = nil
                    return next
                })
                var m2 = z2RSInitialState(transaction)
                m2.addOperation(.UpdateChatListFilter(id: 3, filter: filter3UpdatedApi))
                let f2 = AccountFinalState(state: m2, shouldPoll: false, incomplete: false, discard: false)
                _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: f2, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)

                _ = updateChatListFiltersState(transaction: transaction, { state in
                    var next = state
                    next.remoteFilters = nil
                    return next
                })
                var m3 = z2RSInitialState(transaction)
                m3.addOperation(.UpdateChatListFilter(id: 4, filter: nil))
                let f3 = AccountFinalState(state: m3, shouldPoll: false, incomplete: false, discard: false)
                _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: f3, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)

                let finalFilters = (transaction.getPreferencesEntry(key: PreferencesKeys.chatListFilters)?.get(ChatListFiltersState.self)?.filters ?? []).map { $0.id }
                let restoredMin: Int32
                if case let .ifHasMessagesOrOneOf(_, _, minTs) = transaction.getPeerChatListInclusion(c400) {
                    restoredMin = minTs ?? -1
                } else {
                    restoredMin = -2
                }
                let excludedGroup: Bool
                if case .notIncluded = transaction.getPeerChatListInclusion(g302) {
                    excludedGroup = true
                } else {
                    excludedGroup = false
                }
                return [
                    "orderedIds": orderedIds,
                    "finalFilters": finalFilters,
                    "restoredMin": restoredMin,
                    "excludedGroup": excludedGroup,
                ]
            })
            output = res

        case "threads_settings_peers_readstates_stateadvance_verify":
            let botForumApi: Api.User = try z2RSParse(input["botForum"])
            let selfUserApi: Api.User = try z2RSParse(input["selfUser"])
            let verifyChanApi: Api.Chat = try z2RSParse(input["verifyChan"])
            let botId = botForumApi.peerId
            engine.enqueue("messages.getForumTopicsByID", [.error("TOPIC_ID_INVALID")])
            let u201 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(201))
            let c400 = verifyChanApi.peerId
            let c406 = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(406))

            let res = try host.first(account.postbox.transaction { transaction -> [String: Any] in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: [verifyChanApi], users: [botForumApi, selfUserApi]))
                let threadData = MessageHistoryThreadData(creationDate: 100, isOwnedByMe: false, author: botId, info: EngineMessageHistoryThread.Info(title: "BotT", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 10, maxOutgoingReadId: 5, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: botId, threadId: 10, info: StoredMessageHistoryThreadInfo(threadData)!)
                transaction.resetIncomingReadStates([u201: [Namespaces.Message.Cloud: .indexBased(maxIncomingReadIndex: MessageIndex.lowerBound(peerId: u201), maxOutgoingReadIndex: MessageIndex.lowerBound(peerId: u201), count: 0, markedUnread: false)]])

                transaction.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: nil)
                var mGroups = z2RSInitialState(transaction)
                mGroups.updateGlobalNotificationSettings(.groups, notificationSettings: MessageNotificationSettings(enabled: false, displayPreviews: false, sound: .none, storySettings: .default))
                _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: AccountFinalState(state: mGroups, shouldPoll: false, incomplete: false, discard: false), removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)

                transaction.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: nil)
                var mChannels = z2RSInitialState(transaction)
                mChannels.updateGlobalNotificationSettings(.channels, notificationSettings: MessageNotificationSettings(enabled: false, displayPreviews: false, sound: .none, storySettings: .default))
                _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: AccountFinalState(state: mChannels, shouldPoll: false, incomplete: false, discard: false), removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)

                var mMain = z2RSInitialState(transaction)
                mMain.updateGlobalNotificationSettings(.privateChats, notificationSettings: MessageNotificationSettings(enabled: false, displayPreviews: false, sound: .none, storySettings: .default))
                mMain.updateNewBotConnection(confirmed: false, botId: u201, date: 1500, device: "Mac", location: "DXB")
                mMain.addOperation(.UpdateReadThread(peerId: botId, threadId: 10, readMaxId: 25, isIncoming: false, mainChannelMessage: nil))
                mMain.updatePeer(accountPeerId, { peer in
                    guard let user = peer as? TelegramUser else { return peer }
                    var flags = user.flags
                    flags.insert(.isPremium)
                    return TelegramUser(id: user.id, accessHash: user.accessHash, firstName: user.firstName, lastName: user.lastName, username: user.username, phone: user.phone, photo: user.photo, botInfo: user.botInfo, restrictionInfo: user.restrictionInfo, flags: flags, emojiStatus: user.emojiStatus, usernames: user.usernames, storiesHidden: user.storiesHidden, nameColor: user.nameColor, backgroundEmojiId: user.backgroundEmojiId, profileColor: user.profileColor, profileBackgroundEmojiId: user.profileBackgroundEmojiId, subscriberCount: user.subscriberCount, verificationIconFileId: user.verificationIconFileId)
                })
                mMain.updateChannelSynchronizedUntilMessage(c406, id: 15)
                mMain.resetReadState(u201, namespace: Namespaces.Message.Cloud, maxIncomingReadId: 5, maxOutgoingReadId: 5, maxKnownId: 5, count: 0, markedUnread: false)
                let replayed = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: AccountFinalState(state: mMain, shouldPoll: false, incomplete: false, discard: false), removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)!

                transaction.setPeerChatState(c400, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                var mVerify = z2RSInitialState(transaction, peerIds: Set([c400]))
                mVerify.updateChannelState(c400, pts: 11)
                transaction.setPeerChatState(c400, state: ChannelState(pts: 20, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                let verifyFinal = AccountFinalState(state: mVerify, shouldPoll: false, incomplete: false, discard: false)
                let rejectionReason: String
                if case let .channelStateChanged(ids)? = ReplayRejection.verify(transaction, finalState: mVerify) {
                    rejectionReason = "channel:\(ids.map { $0.id._internalGetInt64Value() })"
                } else {
                    rejectionReason = "other"
                }
                let rejected = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: verifyFinal, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified) == nil
                let accNilMatch = ReplayRejection.accountStateMatches(stored: nil, snapshot: AuthorizedAccountState.State(pts: 1, qts: 0, date: 0, seq: 0))
                let chNilMatch = ReplayRejection.channelStateMatches(stored: nil, snapshot: AccountStateChannelState(pts: 10))

                let botThreadOut = transaction.getMessageHistoryThreadInfo(peerId: botId, threadId: 10)?.data.get(MessageHistoryThreadData.self)?.maxOutgoingReadId ?? -1
                let botConnCount = transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.NewBotConnectionReviews).count
                let c406Pts = (transaction.getPeerChatState(c406) as? ChannelState)?.pts ?? -1
                let c406Sync = (transaction.getPeerChatState(c406) as? ChannelState)?.synchronizedUntilMessageId ?? -1
                let globalPrivEnabled = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.remote.privateChats.enabled ?? true
                return [
                    "botThreadOut": botThreadOut,
                    "botConnCount": botConnCount,
                    "isPremiumUpdated": replayed.isPremiumUpdated,
                    "c406Pts": c406Pts,
                    "c406Sync": c406Sync,
                    "globalPrivEnabled": globalPrivEnabled,
                    "rejected": rejected,
                    "rejectionReason": rejectionReason,
                    "accNilMatch": accNilMatch,
                    "chNilMatch": chNilMatch,
                ]
            })
            output = res

        case "channel_polling_and_snapshot":
            let botForumApi: Api.User = try z2RSParse(input["botForum"])
            let linkedChanApi: Api.Chat = try z2RSParse(input["linkedChan"])
            let notIncChanApi: Api.Chat = try z2RSParse(input["notIncChan"])
            let chanDiffApi: Api.updates.ChannelDifference = try z2RSParse(input["chanDiff"])
            let botId = botForumApi.peerId
            engine.enqueue("messages.getForumTopicsByID", [.error("TOPIC_ID_INVALID")])
            let linkedChanId = linkedChanApi.peerId
            let notIncChanId = notIncChanApi.peerId
            let commId = peerIdFromApiCommunityId(450)
            let u201 = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(201))
            let community = TelegramCommunity(id: commId, accessHash: .personal(77), title: "Comm", photo: [], creationDate: 100, participationStatus: .member, flags: [], collapsedInDialogs: true, adminRights: nil, defaultBannedRights: nil)

            let (botPeer, botState, snapSummary) = try host.first(account.postbox.transaction { transaction -> (Peer, AccountMutableState, [String: Any]) in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: [linkedChanApi, notIncChanApi], users: [botForumApi]))
                updatePeersCustom(transaction: transaction, peers: [community], update: { _, updated in updated })
                transaction.updatePeerChatListInclusion(notIncChanId, inclusion: .notIncluded)
                transaction.updatePeerChatListInclusion(linkedChanId, inclusion: .notIncluded)
                transaction.updatePeerChatListInclusion(commId, inclusion: .notIncluded)
                transaction.updateCurrentPeerNotificationSettings([linkedChanId: TelegramPeerNotificationSettings.defaultSettings, commId: TelegramPeerNotificationSettings.defaultSettings])
                transaction.setPeerChatState(u201, state: RegularChatState(invalidatedPts: 5))
                transaction.resetIncomingReadStates([u201: [Namespaces.Message.Cloud: .indexBased(maxIncomingReadIndex: MessageIndex.lowerBound(peerId: u201), maxOutgoingReadIndex: MessageIndex.lowerBound(peerId: u201), count: 0, markedUnread: false)]])
                let botThreadData = MessageHistoryThreadData(creationDate: 100, isOwnedByMe: false, author: botId, info: EngineMessageHistoryThread.Info(title: "BotT", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 10, maxOutgoingReadId: 5, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: botId, threadId: 10, info: StoredMessageHistoryThreadInfo(botThreadData)!)

                let pollNotInc = channelPollInitialState(transaction, peerId: notIncChanId)
                let snap = z2RSInitialState(transaction, peerIds: Set([u201, linkedChanId, commId]), requireLocal: Set([u201, linkedChanId, commId]))
                let botSnap = channelPollInitialState(transaction, peerId: botId)!
                let summary: [String: Any] = [
                    "pollNotIncHasInfo": pollNotInc?.1.peerChatInfos[notIncChanId] != nil,
                    "snapLinkedHasInfo": snap.peerChatInfos[linkedChanId] != nil,
                    "snapCommHasInfo": snap.peerChatInfos[commId] != nil,
                    "snapU201ReadMax": snap.readInboxMaxIds[u201] != nil,
                ]
                return (botSnap.0, botSnap.1, summary)
            })
            let outcome = try host.first(applyChannelDifference(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, peer: botPeer, difference: chanDiffApi, state: botState, references: .storeFirst))
            var addCount = 0
            var editCount = 0
            for op in outcome.state.operations {
                if case let .AddMessages(msgs, _) = op { addCount += msgs.count }
                if case .EditMessage = op { editCount += 1 }
            }
            output = snapSummary
            output["addCount"] = addCount
            output["editCount"] = editCount

        case "diff_policy_and_slow_replayer":
            let diffEmptyHex = input["diffEmpty"] as! String
            let noTlEngine = ScriptedEngine()
            noTlEngine.enqueue("updates.getDifference", [.value(z2RSData(diffEmptyHex))])
            let keys = Atomic<[String: Data]>(value: [:])
            let keychain = Keychain(get: { key in keys.with { $0[key] } }, set: { key, data in
                _ = keys.modify { var next = $0; next[key] = data; return next }
            }, remove: { key in
                _ = keys.modify { var next = $0; next[key] = nil; return next }
            })
            let netDir = dir.appendingPathComponent("net-notl").path
            try FileManager.default.createDirectory(atPath: netDir, withIntermediateDirectories: true)
            let netArgs = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: SessionContractEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: noTlEngine)
            let noTlNet = try host.first(initializedNetwork(accountId: AccountRecordId(rawValue: 9901), arguments: netArgs, supplementary: true, datacenterId: 2, keychain: keychain, basePath: netDir, testingEnvironment: true, languageCode: nil, proxySettings: nil, networkSettings: nil, phoneNumber: nil, useRequestTimeoutTimers: false, appConfiguration: AppConfiguration.defaultValue, awaitsLaunchLead: false))
            let diffResp = try host.first(requestDifference(network: noTlNet, from: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1000, seq: 0), ptsTotalLimit: nil, policy: .mainApp) |> `catch` { _ -> Signal<Api.updates.Difference, NoError> in .complete() })
            let gotEmpty: Bool
            if case .differenceEmpty = diffResp { gotEmpty = true } else { gotEmpty = false }

            let c400 = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(400))
            _ = try host.first(recordRefusedInlineChannelResets(postbox: account.postbox, channels: [(peerId: c400, pts: 5)]))

            let replayer = FinalStateReplayer(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, encryptionProvider: account.network.encryptionProvider, auxiliaryMethods: account.auxiliaryMethods, messagesRemovedContext: MessagesRemovedContext())
            let slowReplayed = try host.first(account.postbox.transaction { transaction -> Bool in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                var mutable = z2RSInitialState(transaction)
                mutable.updatePeer(accountPeerId, { peer in
                    Thread.sleep(forTimeInterval: 1.05)
                    return peer
                })
                let finalState = AccountFinalState(state: mutable, shouldPoll: false, incomplete: false, discard: false)
                return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction) != nil
            })
            output = [
                "noTlNil": noTlNet.launchTimeline == nil,
                "gotEmpty": gotEmpty,
                "slowReplayed": slowReplayed,
            ]

        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return output
}
#endif
