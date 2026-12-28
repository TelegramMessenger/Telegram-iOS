#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z1HostTempDir(_ prefix: String) -> URL {
    let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func z1HostPeerId(_ value: Any?) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(fields[0].int32Value), id: PeerId.Id._internalFromInt64Value(fields[1].int64Value))
}

private func z1HostForum(_ peerId: PeerId) -> TelegramChannel {
    TelegramChannel(id: peerId, accessHash: .personal(peerId.id._internalGetInt64Value() + 100), title: "Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func z1HostReply(_ value: [String: Any], gates: inout [String: DispatchGroup]) -> ScriptedEngine.Reply {
    if let error = value["error"] as? [Any] {
        return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String)
    }
    let data = Data((value["ok"] as! [NSNumber]).map { $0.uint8Value })
    if let gateName = value["gate"] as? String {
        let group = gates[gateName] ?? {
            let g = DispatchGroup()
            g.enter()
            gates[gateName] = g
            return g
        }()
        return .after(group, delay: .milliseconds(0), data)
    }
    return .value(data)
}

private func observeHostLifecycle(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let single = input["single"] as! Bool
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        var gates: [String: DispatchGroup] = [:]
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map { z1HostReply($0, gates: &gates) })
        }
        defer {
            for (_, g) in gates {
                g.leave()
            }
            gates.removeAll()
        }

        let dir = z1HostTempDir("z1-host-life")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1HostLife")

        let userPeer = z1HostPeerId(input["user"])
        let forum1 = z1HostPeerId(input["forum1"])
        let forum2 = z1HostPeerId(input["forum2"])
        let user = host.fixtureUser(userPeer.id._internalGetInt64Value())

        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [user, z1HostForum(forum1), z1HostForum(forum2)], update: { _, updated in updated })
            transaction.setPeerChatState(forum1, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
            transaction.setPeerChatState(forum2, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
            transaction.resetIncomingReadStates([userPeer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 10, maxOutgoingReadId: 0, maxKnownId: 10, count: 0, markedUnread: false)]])
            transaction.resetMessageCounter(MessageCounterKey(peerId: forum1, threadId: 1, kind: .mention), holeUpperBound: 5, count: 1, confirmed: false, answerMessageIds: [])
            transaction.resetMessageCounter(MessageCounterKey(peerId: forum2, threadId: 1, kind: .mention), holeUpperBound: 5, count: 1, confirmed: false, answerMessageIds: [])
            transaction.resetMessageCounter(MessageCounterKey(peerId: forum2, threadId: nil, kind: .mention), holeUpperBound: 5, count: 1, confirmed: false, answerMessageIds: [])
        })

        var impl: AccountStateManager.Impl?
        var core: SyncCoreHosting!
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: single ? .oneMachine : .core, refsSkeletons: SyncCoreRefsSkeletons())
            instance.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: Set([.appConfiguration])))
            impl = instance
            core = instance.core!
        }
        defer {
            queue.sync {
                core = nil
                impl = nil
            }
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: dir)
        }

        let holeKeep = ChatListHolesEntry(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Cloud, id: 10), timestamp: 100)))
        let holeDrop = ChatListHolesEntry(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Cloud, id: 20), timestamp: 200)))
        let holeUnshown = ChatListHolesEntry(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Cloud, id: 30), timestamp: 300)))

        let entryA = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: userPeer, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 1), end: MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 5)), space: .everywhere, count: 10, userId: nil)
        let entryB = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: userPeer, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 6), end: MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 10)), space: .everywhere, count: 10, userId: nil)
        let unshownHist = syncCoreHistoryEntry(entryB, space: 99)

        let nonVisibleWork = SyncCoreRefsWork(identity: SyncCoreRefsIdentity(kind: 1, keyPeer: userPeer.toInt64(), sourcePeer: userPeer.toInt64(), sourceNamespace: Namespaces.Message.Cloud, sourceId: 1, target: 2, targetPeer: userPeer.toInt64()), visible: false, source: MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 1))

        let endedA = Atomic<Bool>(value: false)
        let endedB = Atomic<Bool>(value: false)

        queue.sync {
            core.feedChannel(.pushed(group: .tooLong(channel: SyncCoreChannelId(forum1.id._internalGetInt64Value()), stored: nil, reachable: true, pts: 15), source: SyncCoreGroupsBox(groups: [])))
            core.feedChatList(.wanted(hole: SyncCoreChatListHoleKey(holeKeep).hole))
            core.feedChatList(.wanted(hole: SyncCoreChatListHoleKey(holeDrop).hole))
            core.startOthers(storedChatListHoles: Set([SyncCoreChatListHoleKey(holeKeep)]))
            core.enableRefresh()
            core.launch(foreground: .single(false), connected: .single(true))
        }

        let diffDeadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("updates.getDifference").isEmpty && Date() < diffDeadline {
            usleep(2000)
        }
        queue.sync {
            core.refsStoredChanged([nonVisibleWork])
            core.refsStoredChanged([])
            if single {
                core.feedRefs(.wanted(key: SyncCoreRefsSlot(peer: userPeer.toInt64(), kind: 1).key, gen: 1, visible: false))
            }
        }
        if let g = gates.removeValue(forKey: "diffGate") {
            g.leave()
        }

        let appCfgDeadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("help.getAppConfig").isEmpty && Date() < appCfgDeadline {
            usleep(2000)
        }

        queue.sync {
            core.pushed([.withPts(updates: [.updateConfig], users: [], chats: [])])
            core.whenHistoryFillEnded(entryA) {
                let _ = endedA.swap(true)
            }
            core.whenHistoryFillEnded(entryB) {
                let _ = endedB.swap(true)
            }
            core.historyFillEnded(entryA)
            core.feedHistory(.wanted(source: .view, entry: unshownHist))
            core.feedChatList(.wanted(hole: SyncCoreChatListHoleKey(holeUnshown).hole))
            if let host2 = core as? SyncCoreHost2 {
                host2.historyFillCommitted(unshownHist, result: nil, committed: .raced)
                host2.feedHistory(.confirmFailed(token: SyncCoreToken(n: 991), error: .definite(code: 400, description: "ERR")))
                host2.counterFillRaced(MessageCounterKey(peerId: userPeer, threadId: nil, kind: .mention))
                host2.feedCounters(.answered(token: SyncCoreToken(n: 992), answer: .failed(error: .definite(code: 400, description: "ERR"))))
                host2.feedCounters(.timerFired(token: SyncCoreToken(n: 993)))
                host2.feedPriority(.chainEnded)
            }
        }

        let appCfg2Deadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("help.getAppConfig").count < 2 && Date() < appCfg2Deadline {
            usleep(2000)
        }

        queue.sync {
            core.showReadStates([SyncCoreReadStateSlot(peerId: userPeer, threadId: nil): SyncCoreReadStateStored(mark: 10, push: true)], threads: false)
        }
        let readDeadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("messages.readHistory").isEmpty && Date() < readDeadline {
            usleep(2000)
        }
        queue.sync {
            core.feedReadState(.dropped(key: SyncCoreReadStateSlot(peerId: userPeer, threadId: nil).key))
        }

        let f1Topic = MessageCounterKey(peerId: forum1, threadId: 1, kind: .mention)
        let f2Topic = MessageCounterKey(peerId: forum2, threadId: 1, kind: .mention)
        let f2Chat = MessageCounterKey(peerId: forum2, threadId: nil, kind: .mention)
        queue.sync {
            core.showMessageCounters(context: 1, keys: Set([f1Topic, f2Topic, f2Chat]))
        }
        let topicConfirmDeadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("messages.getForumTopicsByID").count < 2 && Date() < topicConfirmDeadline {
            usleep(2000)
        }
        if let g = gates.removeValue(forKey: "topicF1") {
            g.leave()
        }
        usleep(50000)
        if let g = gates.removeValue(forKey: "topicF2") {
            g.leave()
        }
        let peerDialogDeadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("messages.getPeerDialogs").isEmpty && Date() < peerDialogDeadline {
            usleep(2000)
        }

        queue.sync {
            core.tearDown()
            core.feedChatList(.unwanted(hole: SyncCoreChatListHoleKey(holeKeep).hole))
            core.feedTopicList(.unwanted(hole: SyncCoreTopicListHoleKey(ForumTopicListHolesEntry(peerId: forum1, index: nil)).hole))
            core.feedRefs(.dropped(key: SyncCoreRefsSlot(peer: userPeer.toInt64(), kind: 0).key))
            core.feedReadState(.dropped(key: SyncCoreReadStateSlot(peerId: userPeer, threadId: nil).key))
            core.feedCounters(.visible(keys: []))
            core.counterReadAllEnded(f2Chat, remaining: nil)
            core.feedOutbox(.removed(slot: SyncCoreOutboxLogSlot(tag: .savedGifs, peerId: PeerId(0), threadId: nil).lean))
            core.feedChannel(.storeChanged(channel: SyncCoreChannelId(forum1.id._internalGetInt64Value()), stored: nil))
            if let host1 = core as? SyncCoreHost {
                host1.feedPriority(.chainEnded)
            }
            if let host2 = core as? SyncCoreHost2 {
                host2.feedPriority(.chainEnded)
                host2.pageCommitted(.chatList(input: .committed(token: SyncCoreToken(n: 1), result: .applied)), positions: [])
            }
            core.priorityFirstPageRead(entries: [], holeAbove: false)
        }

        result["endedA"] = endedA.with { $0 }
        result["endedB"] = endedB.with { $0 }
        result["appConfigCount"] = engine.payloads("help.getAppConfig").count
        result["readHistoryCount"] = engine.payloads("messages.readHistory").count
        result["forumTopicsCount"] = engine.payloads("messages.getForumTopicsByID").count
        result["peerDialogsCount"] = engine.payloads("messages.getPeerDialogs").count
    }
    return result
}

private func observeTimersAndTeardown(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let single = input["single"] as! Bool
    let savedScale = SyncCoreHost.refreshTimeScale
    SyncCoreHost.refreshTimeScale = 0.001
    defer {
        SyncCoreHost.refreshTimeScale = savedScale
    }
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        var gates: [String: DispatchGroup] = [:]
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map { z1HostReply($0, gates: &gates) })
        }

        let dir = z1HostTempDir("z1-host-timers")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1HostTimers")

        let userPeer = z1HostPeerId(input["user"])
        let forumPeer = z1HostPeerId(input["forum"])
        let user = host.fixtureUser(userPeer.id._internalGetInt64Value())
        let hole = ChatListHolesEntry(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 50), timestamp: 500)))
        let histEntry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: userPeer, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 1), end: MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 5)), space: .everywhere, count: 10, userId: nil)
        let topicEntry = ForumTopicListHolesEntry(peerId: forumPeer, index: nil)
        let refWork = SyncCoreRefsWork(identity: SyncCoreRefsIdentity(kind: 1, keyPeer: userPeer.toInt64(), sourcePeer: userPeer.toInt64(), sourceNamespace: Namespaces.Message.Cloud, sourceId: 1, target: 2, targetPeer: userPeer.toInt64()), visible: true, source: MessageId(peerId: userPeer, namespace: Namespaces.Message.Cloud, id: 1))
        let counterKey = MessageCounterKey(peerId: userPeer, threadId: nil, kind: .mention)

        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [user, z1HostForum(forumPeer)], update: { _, updated in updated })
            transaction.addChatListHole(groupId: .root, hole: hole.hole)
            transaction.addHole(peerId: userPeer, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 10)
            transaction.resetIncomingReadStates([userPeer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 5, maxOutgoingReadId: 0, maxKnownId: 5, count: 0, markedUnread: false)]])
            transaction.resetMessageCounter(counterKey, holeUpperBound: 5, count: 1, confirmed: false, answerMessageIds: [])
            transaction.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeSavedGifs, tagLocalIndex: .manual(1), tagMergedIndex: .automatic, contents: SynchronizeSavedGifsOperation(content: .sync))
            syncCoreUpdatePendingSyncReferences(transaction: transaction, { _ in
                [PendingSyncReferences.Item(kind: 1, keyPeer: userPeer.toInt64(), sourcePeer: userPeer.toInt64(), sourceNamespace: Namespaces.Message.Cloud, sourceId: 1, target: 2, targetPeer: userPeer.toInt64(), visible: true)]
            })
        })

        var impl: AccountStateManager.Impl?
        var core: SyncCoreHosting!
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: single ? .oneMachine : .core, refsSkeletons: SyncCoreRefsSkeletons())
            instance.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: Set([.appConfiguration])))
            impl = instance
            core = instance.core!
            core.startOthers()
        }
        defer {
            queue.sync {
                core = nil
                impl = nil
            }
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: dir)
        }

        let outboxAttempts = Atomic<Int>(value: 0)
        let outboxRunner = SyncCoreOutboxRunner(pick: .oldest, run: { _, _, _, attempt in
            let n = outboxAttempts.modify { $0 + 1 }
            if n == 1 {
                return attempt.send(Signal<Void, MTRpcError>.fail(MTRpcError(errorCode: 500, errorDescription: "INTERNAL")!), logTag: "Test", describe: { "outbox" })
                |> `catch` { _ in .complete() }
            }
            return .complete()
        })

        queue.sync {
            if !single {
                core.launch(foreground: .single(false), connected: .single(true))
            } else {
                core.enableRefresh()
                core.launch(foreground: .single(false), connected: .single(true))
            }
            core.showChatListHoles([hole])
            core.showHistoryHoles(Set([histEntry]), pendingReferences: nil)
            core.showTopicListHoles([topicEntry])
            core.showReadStates([SyncCoreReadStateSlot(peerId: userPeer, threadId: nil): SyncCoreReadStateStored(mark: 5, push: true)], threads: false)
            core.refsStoredChanged([refWork])
            core.showMessageCounters(context: 1, keys: Set([counterKey]))
            core.showOutboxEntries(tag: .savedGifs, entries: [SyncCoreOutboxStoredEntry(slot: SyncCoreOutboxLogSlot(tag: .savedGifs, peerId: PeerId(0), threadId: nil), tagLocalIndex: 1, pull: false)], flush: true, runner: outboxRunner)
        }

        let targetCount = single ? 2 : 1
        let deadline = Date(timeIntervalSinceNow: 15.0)
        while Date() < deadline {
            let ready: Bool
            if single {
                ready = (engine.payloads("messages.getDialogs").count + engine.payloads("messages.getPinnedDialogs").count) >= targetCount
                    && engine.payloads("messages.getHistory").count >= targetCount
                    && engine.payloads("messages.getForumTopics").count >= targetCount
                    && engine.payloads("messages.readHistory").count >= targetCount
                    && engine.payloads("messages.getMessages").count >= targetCount
                    && engine.payloads("messages.getPeerDialogs").count >= targetCount
                    && engine.payloads("help.getAppConfig").count >= targetCount
                    && outboxAttempts.with { $0 } >= targetCount
            } else {
                ready = engine.payloads("updates.getDifference").count >= 1
                    && (engine.payloads("messages.getDialogs").count + engine.payloads("messages.getPinnedDialogs").count) >= 1
                    && engine.payloads("messages.getForumTopics").count >= 1
                    && engine.payloads("messages.readHistory").count >= 1
                    && engine.payloads("messages.getMessages").count >= 1
                    && outboxAttempts.with { $0 } >= 1
            }
            if ready {
                break
            }
            usleep(5000)
        }
        if !single {
            usleep(50000)
            queue.sync {
                core.tearDown()
            }
        }

        result["dialogs"] = (engine.payloads("messages.getDialogs").count + engine.payloads("messages.getPinnedDialogs").count) >= targetCount
        result["history"] = single ? (engine.payloads("messages.getHistory").count >= targetCount) : true
        result["topics"] = engine.payloads("messages.getForumTopics").count >= targetCount
        result["readHistory"] = engine.payloads("messages.readHistory").count >= targetCount
        result["messages"] = engine.payloads("messages.getMessages").count >= targetCount
        result["peerDialogs"] = single ? (engine.payloads("messages.getPeerDialogs").count >= targetCount) : true
        result["appConfig"] = single ? (engine.payloads("help.getAppConfig").count >= targetCount) : true
        result["outbox"] = outboxAttempts.with { $0 } >= targetCount
    }
    return result
}

private func observeHost2SettleTimers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        var gates: [String: DispatchGroup] = [:]
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map { z1HostReply($0, gates: &gates) })
        }
        let dir = z1HostTempDir("z1-host2-settle")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1Host2Settle")
        let forumPeer = z1HostPeerId(input["forum"])
        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [z1HostForum(forumPeer)], update: { _, updated in updated })
            transaction.setPeerChatState(forumPeer, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        })
        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost2!
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .oneMachine, refsSkeletons: SyncCoreRefsSkeletons())
            impl = instance
            core = instance.core as? SyncCoreHost2
            core.startOthers()
        }
        defer {
            queue.sync {
                core.tearDown()
                core = nil
                impl = nil
            }
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: dir)
        }
        queue.sync {
            core.feedChannel(.pushed(group: .tooLong(channel: SyncCoreChannelId(forumPeer.id._internalGetInt64Value()), stored: SyncCoreChannelState(pts: 10, invalidated: nil), reachable: true, pts: 20), source: SyncCoreGroupsBox(groups: [])))
        }
        let diffDeadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("updates.getChannelDifference").isEmpty && Date() < diffDeadline {
            usleep(2000)
        }
        let noTimersDone = DispatchSemaphore(value: 0)
        let withTimersFiredImmediately = Atomic<Bool>(value: false)
        queue.sync {
            core.whenChannelWorkSettled(includingTimers: false) {
                noTimersDone.signal()
            }
        }
        let _ = noTimersDone.wait(timeout: .now() + 10.0)
        queue.sync {
            core.whenChannelWorkSettled(includingTimers: true) {
                let _ = withTimersFiredImmediately.swap(true)
            }
        }
        result["withTimersFiredImmediately"] = withTimersFiredImmediately.with { $0 }
    }
    return result
}

func observeLinkedZ1HostGaps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "lifecycle":
        return try observeHostLifecycle(input, host: host)
    case "timers":
        return try observeTimersAndTeardown(input, host: host)
    case "settleTimers":
        return try observeHost2SettleTimers(input, host: host)
    default:
        fatalError()
    }
}
#endif
