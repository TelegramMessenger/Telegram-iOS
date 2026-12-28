#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class R1bLines {
    private let values = Atomic<[String]>(value: [])
    var hook: ((String) -> Void)?

    var all: [String] {
        return self.values.with { $0 }
    }

    func tapped<T>(_ prefix: String, _ body: () throws -> T) rethrows -> T {
        let previousTags = Logger.shared.tapTags
        let previousTap = Logger.shared.tap
        defer {
            Logger.shared.tapTags = previousTags
            Logger.shared.tap = previousTap
        }
        Logger.shared.tapTags = ["State"]
        Logger.shared.tap = { [weak self] _, line in
            guard let self, line.hasPrefix(prefix) else {
                return
            }
            let _ = self.values.modify { $0 + [line] }
            self.hook?(line)
        }
        return try body()
    }
}

private func r1bWait(_ condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: 20.0)
    while !condition() {
        if Date() > deadline {
            return false
        }
        usleep(2000)
    }
    return true
}

private func r1bUserId(_ value: Int64) -> PeerId {
    return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(value))
}

private func r1bChannelId(_ value: Int64) -> PeerId {
    return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(value))
}

private func r1bChannel(_ peerId: PeerId) -> TelegramChannel {
    return TelegramChannel(id: peerId, accessHash: .personal(peerId.id._internalGetInt64Value() + 100), title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func r1bHistoryEntry(_ peerId: PeerId, _ start: Int32, _ finish: Int32) -> MessageHistoryHolesViewEntry {
    return MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: start), end: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: finish)), space: .everywhere, count: 10, userId: nil)
}

private func r1bChatListHole(_ id: Int32) -> SyncCoreChatListHole {
    return SyncCoreChatListHoleKey(ChatListHolesEntry(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(0), namespace: Namespaces.Message.Cloud, id: id), timestamp: id * 10)))).hole
}

private func r1bSlot(_ peerId: PeerId) -> SyncCoreOutboxLogSlot {
    return SyncCoreOutboxLogSlot(tag: .consumeContents, peerId: peerId, threadId: nil)
}

private func r1bLogEntry(_ transaction: Transaction, _ peerId: PeerId) {
    transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SynchronizeConsumeMessageContents, tagLocalIndex: .manual(1), tagMergedIndex: .automatic, contents: SynchronizeSavedGifsOperation(content: .sync))
}

private func r1bSettled(_ core: SyncCoreHost2) -> Bool {
    var fired = false
    core.whenChannelWorkSettled {
        fired = true
    }
    return fired
}

private func r1bWithImplHost(_ host: OfflineAccountCase, prepare: @escaping (Transaction) -> Void, _ body: (Account, ScriptedEngine, Queue, SyncCoreHost2) throws -> Void) throws {
    try host.withAccount { account, engine in
        let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("r1b-host2-\(UUID().uuidString)")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "R1bHost2")
        let _ = try host.first(account.postbox.transaction { transaction -> Void in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            prepare(transaction)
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
            let _ = impl
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: dir)
        }
        try body(account, engine, queue, core)
    }
}

private func r1bPureHost(_ queue: Queue) -> SyncCoreHost2 {
    var core: SyncCoreHost2!
    queue.sync {
        core = SyncCoreHost2(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
    }
    return core
}

private func r1bHex(_ engine: ScriptedEngine, _ method: String) -> String {
    if !r1bWait({ !engine.payloads(method).isEmpty }) {
        return "timeout"
    }
    return engine.payloads(method)[0].map { String(format: "%02x", $0) }.joined()
}

private func observePageCommitted(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let domain = input["domain"] as! String
    let userPeer = r1bUserId(951)
    let channelPeer = r1bChannelId(952)
    let counterKey = MessageCounterKey(peerId: userPeer, threadId: nil, kind: .mention)
    let user = host.fixtureUser(951)
    var result: [String: Any] = [:]

    if domain == "priority" || domain == "refresh" {
        let queue = Queue(name: "R1bPage")
        let core = r1bPureHost(queue)
        let lines = R1bLines()
        lines.tapped("SyncCoreHost: ") {
            queue.sync {
                core.startOthers()
                result["heldBefore"] = core.priorityHeld
                if domain == "priority" {
                    core.pageCommitted(.priority(input: .chainStarted), positions: [])
                } else {
                    core.pageCommitted(.refresh(input: .launched(held: false)), positions: [])
                }
                result["heldAfter"] = core.priorityHeld
                core.tearDown()
            }
        }
        result["lines"] = lines.all
        return result
    }

    try r1bWithImplHost(host, prepare: { transaction in
        updatePeersCustom(transaction: transaction, peers: [user, r1bChannel(channelPeer)], update: { _, updated in updated })
        transaction.setPeerChatState(channelPeer, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        transaction.resetIncomingReadStates([userPeer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 10, maxOutgoingReadId: 0, maxKnownId: 10, count: 0, markedUnread: false)]])
        transaction.resetMessageCounter(counterKey, holeUpperBound: 5, count: 1, confirmed: false, answerMessageIds: [])
        r1bLogEntry(transaction, userPeer)
    }, { account, engine, queue, core in
        switch domain {
        case "account":
            queue.sync {
                core.pageCommitted(.account(input: .launched), positions: [])
                result["recorded"] = core.recorder.recordedCount
            }
            result["request"] = r1bHex(engine, "updates.getDifference")
        case "channels":
            queue.sync {
                core.pageCommitted(.channels(input: .pushed(group: .tooLong(channel: SyncCoreChannelId(952), stored: SyncCoreChannelState(pts: 10, invalidated: nil), reachable: true, pts: 20), source: SyncCoreGroupsBox(groups: []))), positions: [])
            }
            result["request"] = r1bHex(engine, "updates.getChannelDifference")
        case "history":
            let entry = r1bHistoryEntry(userPeer, 1, 5)
            queue.sync {
                core.showHistoryHoles(Set([entry]), pendingReferences: nil)
                result["settledBefore"] = r1bSettled(core)
                core.pageCommitted(.history(input: .unwanted(source: .view, entry: syncCoreHistoryEntry(entry, space: 0))), positions: [])
                result["settledAfter"] = r1bSettled(core)
            }
        case "readState":
            queue.sync {
                core.pageCommitted(.readState(input: .changed(key: SyncCoreReadStateSlot(peerId: userPeer, threadId: nil).key, mark: 10)), positions: [])
            }
            result["request"] = r1bHex(engine, "messages.readHistory")
        case "outbox":
            let carried = Atomic<[[Int32]]>(value: [])
            let runner = SyncCoreOutboxRunner(pick: .all, run: { _, entries, _, _ in
                let _ = carried.modify { $0 + [entries.map { $0.tagLocalIndex }] }
                return .never()
            })
            queue.sync {
                core.showOutboxEntries(tag: .consumeContents, entries: [], flush: false, runner: runner)
                core.pageCommitted(.outbox(input: .added(entry: SyncCoreOutboxEntry(slot: r1bSlot(userPeer).lean, first: 1, last: 1), pull: false)), positions: [])
            }
            let _ = r1bWait({ !carried.with { $0 }.isEmpty })
            result["carried"] = carried.with { $0 }.map { $0.map { Int($0) } }
        case "refs":
            queue.sync {
                core.pageCommitted(.refs(input: .wanted(key: SyncCoreRefsSlot(peer: userPeer.toInt64(), kind: 1).key, gen: 1, visible: true)), positions: [])
            }
            result["request"] = r1bHex(engine, "messages.getMessages")
        case "counters":
            queue.sync {
                core.pageCommitted(.counters(input: .jump(key: counterKey.syncCoreKey, lo: 1, hi: 5)), positions: [])
            }
            result["request"] = r1bHex(engine, "messages.getUnreadMentions")
        default:
            fatalError()
        }
    })
    return result
}

private func observeCancelBreak(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let domain = input["domain"] as! String
    let torn = input["torn"] as! Bool
    let userPeer = r1bUserId(951)
    let user = host.fixtureUser(951)
    var result: [String: Any] = [:]
    try r1bWithImplHost(host, prepare: { transaction in
        updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
    }, { _, _, queue, core in
        var disposed = 0
        let teardown: () -> ActionDisposable = {
            return ActionDisposable {
                disposed += 1
                if torn {
                    core.tearDown()
                }
            }
        }
        queue.sync {
            switch domain {
            case "chatList":
                core.feedChatList(.wanted(hole: r1bChatListHole(10)))
                core.feedChatList(.wanted(hole: r1bChatListHole(20)))
                core.chatListInFlight(SyncCoreToken(n: 0)).set(teardown())
                core.feedChatList(.unwanted(hole: r1bChatListHole(10)))
            case "topicList":
                let first = SyncCoreTopicListHoleKey(ForumTopicListHolesEntry(peerId: r1bChannelId(953), index: nil)).hole
                let second = SyncCoreTopicListHoleKey(ForumTopicListHolesEntry(peerId: r1bChannelId(953), index: StoredPeerThreadCombinedState.Index(timestamp: 100, threadId: 7, messageId: 9))).hole
                core.feedTopicList(.wanted(hole: first))
                core.feedTopicList(.wanted(hole: second))
                core.topicListInFlight(SyncCoreToken(n: 0)).set(teardown())
                core.feedTopicList(.unwanted(hole: first))
            case "readState":
                let keys = (961 ... 964).map { SyncCoreReadStateSlot(peerId: r1bUserId($0), threadId: nil).key }
                for key in keys {
                    core.feedReadState(.changed(key: key, mark: 5))
                }
                core.readStateInFlight(SyncCoreToken(n: 0)).set(teardown())
                core.feedReadState(.dropped(key: keys[0]))
            case "refs":
                let keys = (961 ... 964).map { SyncCoreRefsSlot(peer: r1bUserId($0).toInt64(), kind: 1).key }
                for key in keys {
                    core.feedRefs(.wanted(key: key, gen: 1, visible: true))
                }
                core.refsInFlight(SyncCoreToken(n: 0)).set(teardown())
                core.feedRefs(.dropped(key: keys[0]))
            case "history":
                let lines = R1bLines()
                lines.hook = { line in
                    if line.hasSuffix(" cancelled") {
                        disposed += 1
                        if torn {
                            core.tearDown()
                        }
                    }
                }
                lines.tapped("SyncCoreHost: history fill ") {
                    core.showThreadHole(context: 1, entry: r1bHistoryEntry(userPeer, 1, 5))
                    core.showHistoryHoles(Set([r1bHistoryEntry(userPeer, 6, 10)]), pendingReferences: nil)
                }
            default:
                fatalError()
            }
            result["settled"] = r1bSettled(core)
            result["cancelled"] = disposed
        }
    })
    return result
}

private func observeOutboxBreak(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let torn = input["torn"] as! Bool
    let peers = (961 ... 964).map { r1bUserId($0) }
    var result: [String: Any] = [:]
    try r1bWithImplHost(host, prepare: { transaction in
        for peer in peers {
            r1bLogEntry(transaction, peer)
        }
    }, { account, _, queue, core in
        let ran = Atomic<[Int64]>(value: [])
        let runner = SyncCoreOutboxRunner(pick: .all, run: { _, entries, _, _ in
            let _ = ran.modify { $0 + entries.map { $0.peerId.id._internalGetInt64Value() } }
            return .never()
        })
        var disposed = 0
        queue.sync {
            core.showOutboxEntries(tag: .consumeContents, entries: peers.map { SyncCoreOutboxStoredEntry(slot: r1bSlot($0), tagLocalIndex: 1, pull: false) }, flush: false, runner: runner)
        }
        let _ = r1bWait({ ran.with { $0 }.count >= 3 })
        queue.sync {
            core.outboxInFlight(SyncCoreToken(n: 0)).set(ActionDisposable {
                disposed += 1
                if torn {
                    core.tearDown()
                }
            })
            core.feedOutbox(.removed(slot: r1bSlot(peers[0]).lean))
        }
        if !torn {
            let _ = r1bWait({ ran.with { $0 }.count >= 4 })
        }
        let _ = try host.first(account.postbox.transaction { _ -> Void in })
        queue.sync {
            result["cancelled"] = disposed
        }
        result["ran"] = ran.with { $0 }
    })
    return result
}

private func observeDrainBreak(_ input: [String: Any]) -> Any {
    let drain = input["drain"] as! String
    let torn = input["torn"] as! Bool
    let queue = Queue(name: "R1bDrain")
    let core = r1bPureHost(queue)
    let lines = R1bLines()
    let armed = Atomic<Bool>(value: false)
    let triggers = ["account": "priority status idle", "channel": "priority status chatListCurrent", "priority": "priority status chatListCurrent", "made": "priority status chatListCurrent", "refresh": "refresh "]
    let trigger = triggers[drain]!
    lines.hook = { line in
        if line.contains(trigger) && torn && armed.swap(false) {
            core.tearDown()
        }
    }
    let channel = SyncCoreChannelId(952)
    let page = [SyncCoreFirstPageEntry(peerId: r1bChannelId(952), index: ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: r1bChannelId(952), namespace: Namespaces.Message.Cloud, id: 3), timestamp: 30)))]
    lines.tapped("SyncCoreHost: ") {
        queue.sync {
            switch drain {
            case "account":
                let _ = armed.swap(true)
                core.feed(.launched)
                core.feed(.pollInputs(token: SyncCoreToken(n: 0), inputs: SyncCorePollInputs(stored: SyncCoreAccountState(pts: 10, qts: 1, date: 100, seq: 1), ptsTotalLimit: nil)))
                core.feed(.answered(token: SyncCoreToken(n: 1), answer: .differenceEmpty(date: 101, seq: 1, content: NSObject())))
                for n in 2 ..< 8 {
                    let token = SyncCoreToken(n: UInt64(n))
                    core.feed(.committed(token: token, result: .applied(events: nil, forcesPoll: false)))
                    core.feed(.chainEnded(token: token, taken: false))
                    core.feed(.dispatched(token: token, incoming: nil))
                }
            case "channel":
                core.startOthers()
                core.launch(foreground: .never(), connected: .single(false))
                core.feedChannel(.pushed(group: .tooLong(channel: channel, stored: SyncCoreChannelState(pts: 10, invalidated: nil), reachable: true, pts: 20), source: SyncCoreGroupsBox(groups: [])))
                core.priorityFirstPageRead(entries: page, holeAbove: false)
                core.feedPriority(.chainEnded)
                let _ = armed.swap(true)
                core.feedChannel(.stateRead(token: SyncCoreToken(n: 0), stored: SyncCoreChannelState(pts: 10, invalidated: nil)))
                core.feedChannel(.answered(token: SyncCoreToken(n: 1), request: .difference(channel: channel, pts: 10, limit: 2), answer: .unavailable))
            case "priority":
                core.startOthers()
                core.launch(foreground: .never(), connected: .single(false))
                core.priorityFirstPageRead(entries: [], holeAbove: false)
                let _ = armed.swap(true)
                core.feedPriority(.chainEnded)
            case "made":
                core.startOthers()
                core.launch(foreground: .never(), connected: .single(false))
                core.priorityFirstPageRead(entries: [], holeAbove: false)
                let _ = armed.swap(true)
                core.priorityFirstPageRead(entries: [], holeAbove: false, thenChainEnded: 1)
            case "refresh":
                core.startOthers()
                core.enableRefresh()
                core.launch(foreground: .never(), connected: .single(false))
                let _ = armed.swap(true)
                core.feedPriority(.idle)
            default:
                fatalError()
            }
            core.tearDown()
        }
    }
    return ["lines": lines.all]
}

private func observeResumeCap() -> Any {
    let savedCap = SyncCoreHost.priorityCapMillis
    SyncCoreHost.priorityCapMillis = 1500
    defer {
        SyncCoreHost.priorityCapMillis = savedCap
    }
    let queue = Queue(name: "R1bResume")
    let core = r1bPureHost(queue)
    let foreground = ValuePromise<Bool>(false, ignoreRepeated: false)
    let lines = R1bLines()
    var result: [String: Any] = [:]
    lines.tapped("SyncCoreHost: refresh ") {
        queue.sync {
            core.startOthers()
            core.enableRefresh()
            core.launch(foreground: foreground.get(), connected: .single(true))
            core.feedPriority(.idle)
            result["released"] = lines.all
            foreground.set(true)
            core.feedRefresh(.answered(token: SyncCoreToken(n: 0), next: nil))
            result["held"] = lines.all
        }
        result["capped"] = r1bWait({ lines.all.count > 4 })
        queue.sync {
            core.tearDown()
        }
    }
    result["after"] = lines.all
    return result
}

private func observeTornWake(_ input: [String: Any]) -> Any {
    let torn = input["torn"] as! Bool
    let savedCap = SyncCoreHost.priorityCapMillis
    SyncCoreHost.priorityCapMillis = 200
    defer {
        SyncCoreHost.priorityCapMillis = savedCap
    }
    let queue = Queue(name: "R1bWake")
    let core = r1bPureHost(queue)
    let lines = R1bLines()
    var result: [String: Any] = [:]
    lines.tapped("SyncCoreHost: background ") {
        queue.sync {
            core.startOthers()
            core.launch(foreground: .never(), connected: .single(true))
            if torn {
                core.tearDown()
            }
        }
        if torn {
            usleep(600000)
            queue.sync {
                core.enableRefresh()
            }
        } else {
            let _ = r1bWait({
                var held = true
                queue.sync {
                    held = core.priorityHeld
                }
                return !held
            })
        }
        queue.sync {
            result["held"] = core.priorityHeld
            result["capReleases"] = core.priorityCapReleases
            core.tearDown()
        }
    }
    result["lines"] = lines.all
    return result
}

private func observeTornUnwant() -> Any {
    let queue = Queue(name: "R1bUnwant")
    let torn = r1bPureHost(queue)
    let live = r1bPureHost(queue)
    let lines = R1bLines()
    var result: [String: Any] = [:]
    lines.tapped("SyncCoreHost: history ") {
        queue.sync {
            torn.startOthers()
            torn.tearDown()
            torn.showPreloadHoles([r1bHistoryEntry(r1bUserId(951), 1, 5)])
            torn.showPreloadHoles([])
            live.startOthers()
            live.showPreloadHoles([r1bHistoryEntry(r1bUserId(952), 1, 5)])
            live.showPreloadHoles([])
        }
        result["flushed"] = r1bWait({ lines.all.count >= 3 })
        queue.sync {
            torn.tearDown()
            live.tearDown()
        }
    }
    result["lines"] = lines.all
    return result
}

private func observeReleasedStats(host: OfflineAccountCase) throws -> Any {
    let userPeer = r1bUserId(951)
    let user = host.fixtureUser(951)
    let key = MessageCounterKey(peerId: userPeer, threadId: nil, kind: .mention)
    var result: [String: Any] = [:]
    try r1bWithImplHost(host, prepare: { transaction in
        updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
        transaction.resetMessageCounter(key, holeUpperBound: 5, count: 1, confirmed: false, answerMessageIds: [])
    }, { account, engine, queue, owner in
        weak var released: SyncCoreHost2?
        queue.sync {
            let ephemeral = SyncCoreHost2(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            ephemeral.impl = owner.impl
            ephemeral.startOthers()
            ephemeral.showMessageCounters(context: 1, keys: Set([key]))
            released = ephemeral
        }
        queue.sync {}
        result["released"] = released == nil
        let viewKey = PostboxViewKey.messageCounterStats(keys: Set([key]))
        let seen = Atomic<[Bool]>(value: [])
        let subscription = account.postbox.combinedView(keys: [viewKey]).start(next: { view in
            if let stats = (view.views[viewKey] as? MessageCounterStatsView)?.stats[key] {
                let _ = seen.modify { $0 + [stats.confirmed] }
            }
        })
        defer {
            subscription.dispose()
        }
        let _ = r1bWait({ seen.with { $0 }.last == false })
        let _ = try host.first(account.postbox.transaction { transaction -> Void in
            transaction.resetMessageCounter(key, holeUpperBound: 0, count: 0, confirmed: true, answerMessageIds: [])
        })
        result["confirmed"] = r1bWait({ seen.with { $0 }.last == true })
        queue.sync {}
        result["confirmations"] = engine.payloads("messages.getPeerDialogs").count
    })
    return result
}

func observeLinkedR1bHost2(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "pageCommitted":
        return try observePageCommitted(input, host: host)
    case "cancelBreak":
        return try observeCancelBreak(input, host: host)
    case "outboxBreak":
        return try observeOutboxBreak(input, host: host)
    case "drainBreak":
        return observeDrainBreak(input)
    case "resumeCap":
        return observeResumeCap()
    case "tornWake":
        return observeTornWake(input)
    case "tornUnwant":
        return observeTornUnwant()
    case "releasedStats":
        return try observeReleasedStats(host: host)
    default:
        fatalError()
    }
}
#endif
