#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z1ListsTempDir(_ prefix: String) -> URL {
    let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func z1ListsPeerId(_ value: Any?) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(fields[0].int32Value), id: PeerId.Id._internalFromInt64Value(fields[1].int64Value))
}

private func z1ListsReply(_ value: [String: Any]) -> ScriptedEngine.Reply {
    if let error = value["error"] as? [Any] {
        return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String)
    }
    return .value(Data((value["ok"] as! [NSNumber]).map { $0.uint8Value }))
}

private func z1DrainPostboxAndDrop(_ account: Account, _ queue: Queue, _ body: (SyncCoreHost) -> Void) {
    let done = DispatchSemaphore(value: 0)
    queue.sync {
        var ephemeral: SyncCoreHost? = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
        ephemeral!.startOthers()
        body(ephemeral!)
        let barrier = DispatchSemaphore(value: 0)
        let _ = account.postbox.transaction { _ in
            barrier.signal()
        }.start()
        let _ = barrier.wait(timeout: .now() + 10.0)
        ephemeral = nil
        done.signal()
    }
    let _ = done.wait(timeout: .now() + 10.0)
    let drained = DispatchSemaphore(value: 0)
    queue.async {
        drained.signal()
    }
    let _ = drained.wait(timeout: .now() + 10.0)
}

private func observeChatListPaths(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, _ in
        let dir = z1ListsTempDir("z1-chatlist")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1ChatList")
        let holeIndex = MessageIndex(id: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Cloud, id: 100), timestamp: 1000)
        let holeEntry = ChatListHolesEntry(groupId: .root, hole: ChatListHole(index: holeIndex))
        let holeKey = SyncCoreChatListHoleKey(holeEntry)

        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            transaction.addChatListHole(groupId: .root, hole: holeEntry.hole)
        })

        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost?
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            impl = instance
            core = instance.core as? SyncCoreHost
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

        let emptyFetched = fetchedFirstLaunchPage(root: .dialogs(.init(flags: 0, topics: nil, dialogs: [], messages: [], chats: [], users: [])), archive: nil, accountPeerId: account.peerId)

        queue.sync {
            impl!.syncCoreChatListCommit(core!, token: SyncCoreToken(n: 7001), plan: SyncCoreChatListPlan(hole: holeKey.hole, content: NSObject()))
        }

        let staleEpochBox = SyncCoreChatListPageBox(entry: holeEntry, fetchedChats: emptyFetched, fetchStartedAt: FetchedAnswerAge.now(), resetEpoch: -1, folderChangeMark: 0, pinnedWriteMark: 0, counterMark: 0)
        queue.sync {
            impl!.syncCoreChatListCommit(core!, token: SyncCoreToken(n: 7002), plan: SyncCoreChatListPlan(hole: holeKey.hole, content: staleEpochBox))
        }

        let tooOldBox = SyncCoreChatListPageBox(entry: holeEntry, fetchedChats: emptyFetched, fetchStartedAt: FetchedAnswerAge.now() - FetchedAnswerAge.defaultMaximum - 10.0, resetEpoch: 0, folderChangeMark: 0, pinnedWriteMark: 0, counterMark: 0)
        queue.sync {
            impl!.syncCoreChatListCommit(core!, token: SyncCoreToken(n: 7003), plan: SyncCoreChatListPlan(hole: holeKey.hole, content: tooOldBox))
        }

        let notModifiedResetBox = SyncCoreChatListPageBox(entry: holeEntry, fetchedChats: nil, fetchStartedAt: FetchedAnswerAge.now(), resetEpoch: -1, folderChangeMark: 0, pinnedWriteMark: 0, counterMark: 0)
        queue.sync {
            impl!.syncCoreChatListCommit(core!, token: SyncCoreToken(n: 7004), plan: SyncCoreChatListPlan(hole: holeKey.hole, content: notModifiedResetBox))
        }

        let settleBarrier = DispatchSemaphore(value: 0)
        let _ = account.postbox.transaction { _ in
            settleBarrier.signal()
        }.start()
        let _ = settleBarrier.wait(timeout: .now() + 10.0)
        let qDrain = DispatchSemaphore(value: 0)
        queue.async {
            qDrain.signal()
        }
        let _ = qDrain.wait(timeout: .now() + 10.0)

        z1DrainPostboxAndDrop(account, queue) { ephemeral in
            impl!.syncCoreChatListCommit(ephemeral, token: SyncCoreToken(n: 7005), plan: SyncCoreChatListPlan(hole: holeKey.hole, content: notModifiedResetBox))
        }

        let holesLeft = try host.first(account.postbox.transaction { transaction -> Int in
            transaction.allChatListHoles(groupId: .root).count
        })
        result["holesLeft"] = holesLeft
    }
    return result
}

private func observeTopicListPaths(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map(z1ListsReply))
        }
        let dir = z1ListsTempDir("z1-topiclist")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1TopicList")
        let missingPeer = z1ListsPeerId(input["missingPeer"])
        let savedPeer = z1ListsPeerId(input["savedPeer"])
        let forumPeer = z1ListsPeerId(input["forumPeer"])

        let selfUser = host.fixtureUser(account.peerId.id._internalGetInt64Value())
        let otherUser = host.fixtureUser(savedPeer.id._internalGetInt64Value())
        let forumChannel = TelegramChannel(id: forumPeer, accessHash: .personal(99), title: "Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)

        let boundary = StoredPeerThreadCombinedState.Index(timestamp: 500, threadId: 77, messageId: 88)
        let roundTripEntry = ForumTopicListHolesEntry(peerId: forumPeer, index: boundary)
        let decodedEntry = SyncCoreTopicListHoleKey(roundTripEntry).entry
        let decodedNilEntry = SyncCoreTopicListHoleKey(ForumTopicListHolesEntry(peerId: forumPeer, index: nil)).entry

        let threadMsg = StoreMessage(id: MessageId(peerId: forumPeer, namespace: Namespaces.Message.Cloud, id: 20), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 20, timestamp: 200, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "t", attributes: [], media: [])
        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [selfUser, otherUser, forumChannel], update: { _, updated in updated })
            let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: forumPeer, info: EngineMessageHistoryThread.Info(title: "t20", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 20, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
            transaction.setMessageHistoryThreadInfo(peerId: forumPeer, threadId: 20, info: StoredMessageHistoryThreadInfo(data))
            let _ = transaction.addMessages([threadMsg], location: .UpperHistoryBlock)
        })

        let leftOut = try host.first(account.postbox.transaction { transaction -> [Int64] in
            let item = LoadMessageHistoryThreadsResult.Item(threadId: 20, data: nil, topMessage: 20, unreadMentionsCount: 0, unreadReactionsCount: 0, unreadPollVoteCount: 0, index: StoredPeerThreadCombinedState.Index(timestamp: 200, threadId: 20, messageId: 20), threadPeer: nil)
            let pageResult = LoadMessageHistoryThreadsResult(peerId: forumPeer, items: [item], messages: [], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: [])
            return syncCoreTopicListLeftOut(transaction: transaction, entry: ForumTopicListHolesEntry(peerId: forumPeer, index: nil), result: pageResult)
        })

        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost?
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            impl = instance
            core = instance.core as? SyncCoreHost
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

        let missingHole = SyncCoreTopicListHoleKey(ForumTopicListHolesEntry(peerId: missingPeer, index: nil)).hole
        queue.sync {
            impl!.syncCoreTopicListConfirm(core!, token: SyncCoreToken(n: 7101), hole: missingHole, ids: [10])
        }

        let savedHole = SyncCoreTopicListHoleKey(ForumTopicListHolesEntry(peerId: account.peerId, index: nil)).hole
        queue.sync {
            impl!.syncCoreTopicListConfirm(core!, token: SyncCoreToken(n: 7102), hole: savedHole, ids: [UInt64(bitPattern: savedPeer.toInt64())])
        }
        let deadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("messages.getSavedDialogsByID").isEmpty && Date() < deadline {
            usleep(2000)
        }

        let topEntry = ForumTopicListHolesEntry(peerId: forumPeer, index: nil)
        let topHole = SyncCoreTopicListHoleKey(topEntry).hole
        queue.sync {
            impl!.syncCoreTopicListCommit(core!, token: SyncCoreToken(n: 7103), plan: SyncCoreTopicListPlan(hole: topHole, content: NSObject(), removed: []))
        }

        let emptyPage = LoadMessageHistoryThreadsResult(peerId: forumPeer, items: [], messages: [], pinnedThreadIds: nil, combinedState: PeerThreadCombinedState(validIndexBoundary: nil), users: [], chats: [])
        let tooOldBox = SyncCoreTopicListPageBox(entry: topEntry, result: emptyPage, fetchStartedAt: FetchedAnswerAge.now() - FetchedAnswerAge.defaultMaximum - 10.0, resetEpoch: 0, counterMark: nil)
        queue.sync {
            impl!.syncCoreTopicListCommit(core!, token: SyncCoreToken(n: 7104), plan: SyncCoreTopicListPlan(hole: topHole, content: tooOldBox, removed: []))
        }

        let settleBarrier = DispatchSemaphore(value: 0)
        let _ = account.postbox.transaction { _ in
            settleBarrier.signal()
        }.start()
        let _ = settleBarrier.wait(timeout: .now() + 10.0)
        let qDrain = DispatchSemaphore(value: 0)
        queue.async {
            qDrain.signal()
        }
        let _ = qDrain.wait(timeout: .now() + 10.0)

        z1DrainPostboxAndDrop(account, queue) { ephemeral in
            impl!.syncCoreTopicListCommit(ephemeral, token: SyncCoreToken(n: 7105), plan: SyncCoreTopicListPlan(hole: topHole, content: tooOldBox, removed: []))
        }

        result["decodedIndex"] = decodedEntry.index.map { [Int($0.timestamp), Int($0.threadId), Int($0.messageId)] } ?? []
        result["decodedNilIndex"] = decodedNilEntry.index == nil
        result["leftOut"] = leftOut.map { Int($0) }
        result["savedDialogsByIDCount"] = engine.payloads("messages.getSavedDialogsByID").count
    }
    return result
}

private func observeCounterPaths(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, _ in
        let dir = z1ListsTempDir("z1-counters")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1Counters")
        let peer = z1ListsPeerId(input["peer"])
        let counterKey = MessageCounterKey(peerId: peer, threadId: nil, kind: .mention)

        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
        })

        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost?
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            impl = instance
            core = instance.core as? SyncCoreHost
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

        let fillEnded = Atomic<Bool>(value: false)
        queue.sync {
            core!.fillMessageCounter(key: counterKey, range: 1 ... 10) {
                let _ = fillEnded.swap(true)
            }
            impl!.syncCoreCountersCommit(core!, token: SyncCoreToken(n: 7201), plan: .confirmed(keys: [counterKey.syncCoreKey], content: SyncCoreCountersAnswerBox(.nothing)))
            impl!.syncCoreCountersCommit(core!, token: SyncCoreToken(n: 7202), plan: .rejected(request: .fill(key: counterKey.syncCoreKey, lo: 1, hi: 10), error: .definite(code: 400, description: "CHANNEL_INVALID")))
            impl!.syncCoreCountersCommit(core!, token: SyncCoreToken(n: 7203), plan: .rejected(request: .confirm(keys: [counterKey.syncCoreKey]), error: .definite(code: 400, description: "PEER_ID_INVALID")))
        }

        let doneNilCommitted = DispatchSemaphore(value: 0)
        queue.sync {
            var ephemeral: SyncCoreHost? = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            ephemeral!.startOthers()
            impl!.syncCoreCountersCommit(ephemeral!, token: SyncCoreToken(n: 7204), plan: .confirmed(keys: [counterKey.syncCoreKey], content: SyncCoreCountersAnswerBox(.nothing)))
            ephemeral = nil
            doneNilCommitted.signal()
        }
        let _ = doneNilCommitted.wait(timeout: .now() + 10.0)

        z1DrainPostboxAndDrop(account, queue) { ephemeral in
            impl!.syncCoreCountersSend(ephemeral, token: SyncCoreToken(n: 7205), request: .readAll(key: counterKey.syncCoreKey, version: 0))
            impl!.syncCoreCountersCommit(ephemeral, token: SyncCoreToken(n: 7206), plan: .rejected(request: .readAll(key: counterKey.syncCoreKey, version: 0), error: .definite(code: 400, description: "ERR")))
        }

        let drained = DispatchSemaphore(value: 0)
        queue.async {
            drained.signal()
        }
        let _ = drained.wait(timeout: .now() + 10.0)

        result["fillEnded"] = fillEnded.with { $0 }
    }
    return result
}

func observeLinkedZ1ExecLists(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "chatList":
        return try observeChatListPaths(input, host: host)
    case "topicList":
        return try observeTopicListPaths(input, host: host)
    case "counters":
        return try observeCounterPaths(input, host: host)
    default:
        fatalError()
    }
}
#endif
