#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z1RefsTempDir(_ prefix: String) -> URL {
    let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func z1RefsPeerId(_ value: Any?) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(fields[0].int32Value), id: PeerId.Id._internalFromInt64Value(fields[1].int64Value))
}

private func z1RefsReply(_ value: [String: Any]) -> ScriptedEngine.Reply {
    if let error = value["error"] as? [Any] {
        return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String)
    }
    return .value(Data((value["ok"] as! [NSNumber]).map { $0.uint8Value }))
}

private func observeRefsRegistration(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, _ in
        let peer = z1RefsPeerId(input["peer"])
        let user = host.fixtureUser(peer.id._internalGetInt64Value())
        let msgId = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 50)
        let generalTarget = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 40)
        let replyTarget = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 41)
        let liveStoryId = StoryId(peerId: peer, id: 10)
        let expiredStoryId = StoryId(peerId: peer, id: 11)
        let missingStoryId = StoryId(peerId: peer, id: 12)

        let storedMessage = StoreMessage(
            id: msgId,
            customStableId: nil,
            globallyUniqueId: nil,
            groupingKey: nil,
            threadId: nil,
            timestamp: 1000,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            forwardInfo: nil,
            authorId: peer,
            text: "hi",
            attributes: [
                ReplyMessageAttribute(messageId: replyTarget, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil),
                EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: generalTarget, receiverId: 0)
            ],
            media: [
                TelegramMediaStory(storyId: liveStoryId, isMention: false),
                TelegramMediaStory(storyId: expiredStoryId, isMention: false),
                TelegramMediaStory(storyId: missingStoryId, isMention: false)
            ]
        )

        let state = AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1)
        let initial = AccountInitialState(state: state, peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var mutable = AccountMutableState(initialState: initial, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        mutable.resetForumTopicLists[peer] = .result(LoadMessageHistoryThreadsResult(peerId: peer, items: [], messages: [storedMessage], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: []))
        let storedFromMutable = syncCoreStoredMessages(state: mutable)

        let skeletons = SyncCoreRefsSkeletons()
        let references = PendingMessageReferences()
        skeletons.setReferences(references)

        let liveStory = Stories.StoredItem.item(Stories.Item(id: 10, timestamp: 100, expirationTimestamp: 99999, media: nil, alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, forwardInfo: nil, music: nil, authorId: nil, folderIds: nil))

        let firstItems = try host.first(account.postbox.transaction { transaction -> [[Any]] in
            updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
            let _ = transaction.addMessages([storedMessage], location: .UpperHistoryBlock)
            if let entry = CodableEntry(liveStory) {
                transaction.setStory(id: liveStoryId, value: entry)
            }
            transaction.setStory(id: expiredStoryId, value: CodableEntry(data: Data()))
            syncCoreRegisterReferences(transaction: transaction, messages: [storedMessage], openPeers: Set(), skeletons: skeletons)
            return (transaction.getPreferencesEntry(key: PreferencesKeys.pendingSyncReferences)?.get(PendingSyncReferences.self)?.items ?? []).map { item -> [Any] in
                [Int(item.kind), Int(item.target), item.visible]
            }
        })

        let secondItems = try host.first(account.postbox.transaction { transaction -> [[Any]] in
            syncCoreRegisterReferences(transaction: transaction, messages: [storedMessage], openPeers: Set([peer]), skeletons: skeletons)
            return (transaction.getPreferencesEntry(key: PreferencesKeys.pendingSyncReferences)?.get(PendingSyncReferences.self)?.items ?? []).map { item -> [Any] in
                [Int(item.kind), Int(item.target), item.visible]
            }
        })

        result["storedFromMutableCount"] = storedFromMutable.count
        result["firstItems"] = firstItems
        result["secondItems"] = secondItems
    }
    return result
}

private func observeRefsSendAndCommit(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map(z1RefsReply))
        }
        let dir = z1RefsTempDir("z1-refs")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1Refs")

        let userPeer = z1RefsPeerId(input["userPeer"])
        let forumPeer = z1RefsPeerId(input["forumPeer"])
        let noHashChannelPeer = z1RefsPeerId(input["noHashChannelPeer"])
        let missingPeer = z1RefsPeerId(input["missingPeer"])

        let user = host.fixtureUser(userPeer.id._internalGetInt64Value())
        let forum = TelegramChannel(id: forumPeer, accessHash: .personal(77), title: "Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        let noHashChannel = TelegramChannel(id: noHashChannelPeer, accessHash: nil, title: "NoHash", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)

        let sourceId = MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 10)
        let item1 = PendingSyncReferences.Item(kind: 0, keyPeer: userPeer.toInt64(), sourcePeer: userPeer.toInt64(), sourceNamespace: Namespaces.Message.Cloud, sourceId: 10, target: 1, targetPeer: userPeer.toInt64(), visible: true)
        let item2 = PendingSyncReferences.Item(kind: 2, keyPeer: userPeer.toInt64(), sourcePeer: userPeer.toInt64(), sourceNamespace: Namespaces.Message.Cloud, sourceId: 10, target: 2, targetPeer: userPeer.toInt64(), visible: true)
        let sourceMsg = StoreMessage(id: sourceId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 500, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: userPeer, text: "src", attributes: [], media: [])
        let topicMsg = StoreMessage(id: MessageId(peerId: forumPeer, namespace: Namespaces.Message.Cloud, id: 33), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 33, timestamp: 500, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: userPeer, text: "topic", attributes: [], media: [])

        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [user, forum, noHashChannel], update: { _, updated in updated })
            let _ = transaction.addMessages([sourceMsg, topicMsg], location: .UpperHistoryBlock)
            syncCoreUpdatePendingSyncReferences(transaction: transaction, { _ in [item1, item2] })
        })

        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost?
        let references = PendingMessageReferences()
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            impl = instance
            core = instance.core as? SyncCoreHost
            core?.setPendingMessageReferences(references)
            core?.refsSkeletons.register(Set([sourceId]))
            core?.startOthers()
        }
        defer {
            queue.sync {
                core = nil
                impl = nil
            }
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: dir)
        }

        let work1 = SyncCoreRefsWork(identity: item1.identity, visible: true, source: sourceId)
        let noHashWork = SyncCoreRefsWork(identity: SyncCoreRefsIdentity(kind: 0, keyPeer: noHashChannelPeer.toInt64(), sourcePeer: noHashChannelPeer.toInt64(), sourceNamespace: Namespaces.Message.Cloud, sourceId: 1, target: 2, targetPeer: noHashChannelPeer.toInt64()), visible: true, source: MessageId(peerId: noHashChannelPeer, namespace: Namespaces.Message.Cloud, id: 1))
        let missingStoryWork = SyncCoreRefsWork(identity: SyncCoreRefsIdentity(kind: 2, keyPeer: missingPeer.toInt64(), sourcePeer: userPeer.toInt64(), sourceNamespace: Namespaces.Message.Cloud, sourceId: 10, target: 5, targetPeer: missingPeer.toInt64()), visible: true, source: sourceId)
        let missingTopicWork = SyncCoreRefsWork(identity: SyncCoreRefsIdentity(kind: syncCoreRefsTopicKind, keyPeer: missingPeer.toInt64(), sourcePeer: 0, sourceNamespace: 0, sourceId: 0, target: 9, targetPeer: missingPeer.toInt64()), visible: true, source: nil)

        queue.sync {
            impl!.syncCoreRefsSend(core!, token: SyncCoreToken(n: 6001), slot: SyncCoreRefsSlot(peer: userPeer.toInt64(), kind: 0), items: [work1])
            impl!.syncCoreRefsSend(core!, token: SyncCoreToken(n: 6002), slot: SyncCoreRefsSlot(peer: userPeer.toInt64(), kind: 1), items: [work1])
            impl!.syncCoreRefsSend(core!, token: SyncCoreToken(n: 6003), slot: SyncCoreRefsSlot(peer: noHashChannelPeer.toInt64(), kind: 0), items: [noHashWork])
            impl!.syncCoreRefsSend(core!, token: SyncCoreToken(n: 6004), slot: SyncCoreRefsSlot(peer: missingPeer.toInt64(), kind: 2), items: [missingStoryWork])
            impl!.syncCoreRefsSend(core!, token: SyncCoreToken(n: 6005), slot: SyncCoreRefsSlot(peer: missingPeer.toInt64(), kind: syncCoreRefsTopicKind), items: [missingTopicWork])
            impl!.syncCoreRefsSend(core!, token: SyncCoreToken(n: 6006), slot: SyncCoreRefsSlot(peer: 0, kind: 4), items: [])
        }
        let deadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("messages.getMessages").count < 2 && Date() < deadline {
            usleep(2000)
        }

        let tooOldBox = SyncCoreRefsAnswerBox(content: .nothing, sentAt: FetchedAnswerAge.now() - FetchedAnswerAge.defaultMaximum - 10.0)
        let nothingBox = SyncCoreRefsAnswerBox(content: .nothing, sentAt: FetchedAnswerAge.now())

        let apiTopic = Api.ForumTopic.forumTopic(.init(flags: 0, id: 33, date: 500, peer: .peerChannel(.init(channelId: forumPeer.id._internalGetInt64Value())), title: "NewTopic", iconColor: 0, iconEmojiId: nil, topMessage: 33, readInboxMaxId: 0, readOutboxMaxId: 0, unreadCount: 0, unreadMentionsCount: 0, unreadReactionsCount: 0, unreadPollVotesCount: 0, fromId: .peerUser(.init(userId: userPeer.id._internalGetInt64Value())), notifySettings: .peerNotifySettings(.init(flags: 0, showPreviews: nil, silent: nil, muteUntil: nil, iosSound: nil, androidSound: nil, otherSound: nil, storiesMuted: nil, storiesHideSender: nil, storiesIosSound: nil, storiesAndroidSound: nil, storiesOtherSound: nil)), draft: nil))
        let msgWithTopicBox = SyncCoreRefsAnswerBox(content: .messages([], topics: [(forumPeer, apiTopic)], chats: [], users: []), sentAt: FetchedAnswerAge.now())

        let nilStoriesLease = StoryResolutionLease(postbox: account.postbox, peerId: userPeer, snapshots: [:])
        let nilStoriesBox = SyncCoreRefsAnswerBox(content: .stories(userPeer, ids: [2], nil, nilStoriesLease), sentAt: FetchedAnswerAge.now())

        let nonMonoDialog = Api.SavedDialog.savedDialog(.init(flags: 0, peer: .peerUser(.init(userId: userPeer.id._internalGetInt64Value())), topMessage: 1))
        let fetchedThreads = FetchedForumThreads(items: [.savedDialog(nonMonoDialog)], totalCount: 1, orderByDate: false, pts: nil, messages: [], users: [], chats: [])
        let topicsBox = SyncCoreRefsAnswerBox(content: .topics([(forum, fetchedThreads)]), sentAt: FetchedAnswerAge.now())

        let userSlot0 = SyncCoreRefsSlot(peer: userPeer.toInt64(), kind: 0)
        let topicSlot = SyncCoreRefsSlot(peer: forumPeer.toInt64(), kind: syncCoreRefsTopicKind)

        queue.sync {
            impl!.syncCoreRefsCommit(core!, token: SyncCoreToken(n: 6101), plan: .resolved(key: userSlot0.key, gen: 1, content: tooOldBox), settled: [])
            impl!.syncCoreRefsCommit(core!, token: SyncCoreToken(n: 6102), plan: .resolved(key: userSlot0.key, gen: 1, content: msgWithTopicBox), settled: [work1])
            impl!.syncCoreRefsCommit(core!, token: SyncCoreToken(n: 6103), plan: .resolved(key: userSlot0.key, gen: 1, content: nilStoriesBox), settled: [])
            impl!.syncCoreRefsCommit(core!, token: SyncCoreToken(n: 6104), plan: .resolved(key: topicSlot.key, gen: 1, content: topicsBox), settled: [missingTopicWork])
            impl!.syncCoreRefsCommit(core!, token: SyncCoreToken(n: 6105), plan: .resolved(key: SyncCoreRefsSlot(peer: 0, kind: 4).key, gen: 1, content: nothingBox), settled: [])
        }

        let barrier = DispatchSemaphore(value: 0)
        let _ = account.postbox.transaction { _ in
            barrier.signal()
        }.start()
        let _ = barrier.wait(timeout: .now() + 10.0)
        let qDrain = DispatchSemaphore(value: 0)
        queue.async {
            qDrain.signal()
        }
        let _ = qDrain.wait(timeout: .now() + 10.0)

        let postState = try host.first(account.postbox.transaction { transaction -> [String: Any] in
            let topicTitle = transaction.getMessageHistoryThreadInfo(peerId: forumPeer, threadId: 33)?.data.get(MessageHistoryThreadData.self)?.info.title
            let remainingCount = transaction.getPreferencesEntry(key: PreferencesKeys.pendingSyncReferences)?.get(PendingSyncReferences.self)?.items.count ?? 0
            return [
                "topicTitle": topicTitle ?? NSNull(),
                "remainingCount": remainingCount,
                "skeletonStillLoading": references.hasLoadingReferences(messageId: sourceId),
                "getMessagesCount": engine.payloads("messages.getMessages").count
            ]
        })
        result["post"] = postState
    }
    return result
}

func observeLinkedZ1ExecRefs(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "register":
        return try observeRefsRegistration(input, host: host)
    case "sendCommit":
        return try observeRefsSendAndCommit(input, host: host)
    default:
        fatalError()
    }
}
#endif
