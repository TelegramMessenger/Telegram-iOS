#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func number(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any?) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(fields[0].int32Value), id: PeerId.Id._internalFromInt64Value(fields[1].int64Value))
}

private func messageId(_ peer: PeerId, _ value: Any?) -> MessageId {
    MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: (value as! NSNumber).int32Value)
}

private func historySpace(_ value: Any?) -> MessageHistoryHoleOperationSpace {
    if let value = value as? NSNumber {
        return .tag(MessageTags(rawValue: value.uint32Value))
    }
    return .everywhere
}

private func historyEntry(_ value: Any?) -> MessageHistoryHolesViewEntry {
    let fields = value as! [String: Any]
    let peer = peerId(fields["peer"])
    let thread = (fields["thread"] as? NSNumber)?.int64Value
    let direction: MessageHistoryViewRelativeHoleDirection
    if let range = fields["range"] as? [NSNumber] {
        direction = .range(start: messageId(peer, range[0]), end: messageId(peer, range[1]))
    } else {
        direction = .aroundId(messageId(peer, fields["around"]))
    }
    return MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peer, namespace: Namespaces.Message.Cloud, threadId: thread)), direction: direction, space: historySpace(fields["tag"]), count: Int(number(fields["count"])), userId: nil)
}

private func chatListHole(_ value: Any?) -> ChatListHolesEntry {
    let fields = value as! [NSNumber]
    let index = MessageIndex(id: MessageId(peerId: PeerId(fields[3].int64Value), namespace: Namespaces.Message.Cloud, id: fields[2].int32Value), timestamp: fields[1].int32Value)
    return ChatListHolesEntry(groupId: PeerGroupId(rawValue: fields[0].int32Value), hole: ChatListHole(index: index))
}

private func topicHole(_ value: Any?) -> ForumTopicListHolesEntry {
    let fields = value as! [String: Any]
    let index = (fields["index"] as? [NSNumber]).map { StoredPeerThreadCombinedState.Index(timestamp: $0[0].int32Value, threadId: $0[1].int64Value, messageId: $0[2].int32Value) }
    return ForumTopicListHolesEntry(peerId: peerId(fields["peer"]), index: index)
}

private func refsWork(_ value: Any?) -> SyncCoreRefsWork {
    let fields = value as! [String: Any]
    let source = peerId(fields["source"])
    let sourceId = Int32(number(fields["id"]))
    let identity = SyncCoreRefsIdentity(kind: Int32(number(fields["kind"])), keyPeer: peerId(fields["key"]).toInt64(), sourcePeer: source.toInt64(), sourceNamespace: Namespaces.Message.Cloud, sourceId: sourceId, target: number(fields["target"]), targetPeer: peerId(fields["targetPeer"]).toInt64())
    return SyncCoreRefsWork(identity: identity, visible: fields["visible"] as! Bool, source: MessageId(peerId: source, namespace: Namespaces.Message.Cloud, id: sourceId))
}

private func reply(_ value: [String: Any]) -> ScriptedEngine.Reply {
    if let error = value["error"] as? [Any] {
        return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String)
    }
    let data = Data((value["ok"] as! [NSNumber]).map { $0.uint8Value })
    if let delay = value["delay"] as? NSNumber {
        return .after(DispatchGroup(), delay: .milliseconds(delay.intValue), data)
    }
    return .value(data)
}

private func channel(_ value: [String: Any]) -> TelegramChannel {
    let id = peerId(value["peer"])
    let flags: TelegramChannelFlags = value["forum"] != nil ? [.isForum] : []
    let info: TelegramChannelInfo = value["group"] != nil ? .group(TelegramChannelGroupInfo(flags: [])) : .broadcast(TelegramChannelBroadcastInfo(flags: []))
    return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 1000), title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private final class ViewsRun {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    let queue = Queue(name: "LinkedCoreHostViews")
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("core-host-views-\(UUID().uuidString)")
    var impl: AccountStateManager.Impl?
    var core: SyncCoreHosting!
    private let events = Atomic<[Any]>(value: [])
    private let references = PendingMessageReferences()

    init(_ input: [String: Any], host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws {
        self.host = host
        self.account = account
        self.engine = engine
        account.network.shouldKeepConnection.set(.single(true))
        self.accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: self.directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map(reply))
        }
        try self.seed(input["seed"] as? [String: Any] ?? [:])
        let single = input["single"] as! Bool
        let kind = input["extension"] as? Bool ?? false
        self.queue.sync {
            let impl = AccountStateManager.Impl(queue: self.queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: self.accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: single ? .oneMachine : .core, refsSkeletons: SyncCoreRefsSkeletons())
            self.impl = impl
            if kind {
                let core: SyncCoreHosting = single ? SyncCoreHost2(queue: self.queue, gapWaitTimeout: 0.05, kind: .notificationExtension) : SyncCoreHost(queue: self.queue, gapWaitTimeout: 0.05, kind: .notificationExtension)
                core.impl = impl
                self.core = core
            } else {
                self.core = impl.core!
            }
        }
    }

    func finish() {
        self.queue.sync {
            if self.core.kind == .notificationExtension {
                self.core.tearDown()
            }
            self.core = nil
            self.impl = nil
        }
        self.host.drainManager(self.accountManager)
        try? FileManager.default.removeItem(at: self.directory)
    }

    func output() -> [Any] {
        self.events.with { $0 }
    }

    private func log(_ value: Any) {
        let _ = self.events.modify { $0 + [value] }
    }

    private func transaction<T>(_ f: @escaping (Transaction) -> T) throws -> T {
        try self.host.first(self.account.postbox.transaction(f))
    }

    private func seed(_ seed: [String: Any]) throws {
        let accountPeerId = self.account.peerId
        let users = (seed["users"] as? [NSNumber] ?? []).map { self.host.fixtureUser($0.int64Value) }
        let channels = (seed["channels"] as? [[String: Any]] ?? []).map(channel)
        let pts = (seed["channels"] as? [[String: Any]] ?? []).map { ($0["pts"] as? NSNumber)?.int32Value }
        let messages = (seed["messages"] as? [[String: Any]] ?? []).map { value -> StoreMessage in
            let peer = peerId(value["peer"])
            let id = messageId(peer, value["id"])
            let thread = (value["thread"] as? NSNumber)?.int64Value ?? (peer.namespace == Namespaces.Peer.CloudChannel ? 1 : nil)
            return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 1000 + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "seeded", attributes: [], media: [])
        }
        let reads = (seed["reads"] as? [[String: Any]] ?? []).map { value -> (PeerId, Int32, Int32) in
            (peerId(value["peer"]), Int32(number(value["read"])), Int32(number(value["known"])))
        }
        try self.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: users + channels, update: { _, updated in updated })
            for (channel, pts) in zip(channels, pts) {
                if let pts {
                    transaction.setPeerChatState(channel.id, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                }
            }
            let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
            for (peer, read, known) in reads {
                transaction.resetIncomingReadStates([peer: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: read, maxOutgoingReadId: 0, maxKnownId: known, count: 0, markedUnread: false)]])
            }
        }
    }

    private func sync(_ f: () -> Void) {
        self.queue.sync(f)
    }

    private func await(_ name: String, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 5.0)
        while !condition() {
            if Date() > deadline {
                self.log("timeout:\(name)")
                return
            }
            usleep(2000)
        }
    }

    func run(_ action: [String: Any]) throws {
        let op = action["op"] as! String
        switch op {
        case "waitRequests":
            let method = action["method"] as! String
            let count = Int(number(action["count"]))
            self.await(method) { self.engine.payloads(method).count >= count }
        case "requests":
            let method = action["method"] as! String
            self.log([method, self.engine.payloads(method).map { [UInt8]($0).map { Int($0) } }] as [Any])
        case "count":
            let method = action["method"] as! String
            self.log("\(method):\(self.engine.payloads(method).count)")
        case "waitLog":
            let event = action["event"] as! String
            self.await(event) { self.events.with { $0.contains(where: { ($0 as? String) == event }) } }
        case "sleep":
            usleep(useconds_t(number(action["ms"]) * 1000))
        case "settle":
            let semaphore = DispatchSemaphore(value: 0)
            self.sync {
                self.core.whenChannelWorkSettled(includingTimers: action["timers"] as? Bool ?? false) {
                    semaphore.signal()
                }
            }
            if semaphore.wait(timeout: .now() + 5.0) != .success {
                self.log("timeout:settle")
            }
        case "holes":
            let peer = peerId(action["peer"])
            let thread = (action["thread"] as? NSNumber)?.int64Value
            let ranges = try self.transaction { transaction -> [[Int]] in
                transaction.getHoles(peerId: peer, threadId: thread, namespace: Namespaces.Message.Cloud, space: .everywhere, in: 1 ... Int32.max - 1).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
            }
            self.log(["holes", ranges] as [Any])
        case "mark":
            self.log("mark:\(action["name"] as! String)")
        default:
            self.sync {
                self.perform(op, action)
            }
        }
    }

    private func perform(_ op: String, _ action: [String: Any]) {
        var entries: [MessageHistoryHolesViewEntry] {
            (action["entries"] as! [Any]).map(historyEntry)
        }
        var id: Int {
            Int(number(action["id"]))
        }
        switch op {
        case "startOthers":
            self.core.startOthers()
        case "launch":
            self.core.launch(foreground: .single(false))
        case "stop":
            self.core.tearDown()
        case "history":
            self.core.showHistoryHoles(Set(entries), pendingReferences: action["references"] != nil ? self.references : nil)
        case "preload":
            self.core.showPreloadHoles(entries)
        case "thread":
            self.core.showThreadHole(context: id, entry: action["entry"].map(historyEntry))
        case "opener", "sparse":
            let name = "\(op):\(id)"
            let completion: (FetchMessageHistoryHoleResult?) -> Void = { [weak self] result in
                self?.log("\(name):\(result.map { "\($0.ids.map { $0.id })" } ?? "nil")")
            }
            if op == "opener" {
                self.core.fillOpenerHole(historyEntry(action["entry"]), occupied: action["occupied"] != nil, completion: completion)
            } else {
                self.core.fillSparseHole(historyEntry(action["entry"]), completion: completion)
            }
        case "whenEnded":
            let name = "ended:\(id)"
            self.core.whenHistoryFillEnded(historyEntry(action["entry"])) { [weak self] in
                self?.log(name)
            }
        case "resetPeer":
            self.core.resetHistoryPeer(peerId(action["peer"]))
        case "validations":
            let batches = (action["batches"] as! [[String: Any]]).map { value -> SyncCoreHistoryValidation in
                let peer = peerId(value["peer"])
                return SyncCoreHistoryValidation(peerId: peer, threadId: (value["thread"] as? NSNumber)?.int64Value, tag: (value["tag"] as? NSNumber).map { MessageTags(rawValue: $0.uint32Value) }, ids: (value["ids"] as! [Any]).map { messageId(peer, $0) })
            }
            self.core.showHistoryValidations(view: Int32(id), batches: batches)
        case "openPeers":
            self.log(["openPeers", self.core.refsOpenPeers.map { $0.id._internalGetInt64Value() }.sorted()] as [Any])
        case "chatList":
            self.core.showChatListHoles((action["holes"] as! [Any]).map(chatListHole))
        case "chatListAgain":
            self.core.wantChatListHoleAgain(SyncCoreChatListHoleKey(chatListHole(action["hole"])).hole)
        case "topics":
            self.core.showTopicListHoles((action["holes"] as! [Any]).map(topicHole))
        case "topicsAgain":
            self.core.wantTopicListHoleAgain(SyncCoreTopicListHoleKey(topicHole(action["hole"])).hole)
        case "readStates":
            var stored: [SyncCoreReadStateSlot: SyncCoreReadStateStored] = [:]
            for value in action["entries"] as! [[String: Any]] {
                stored[SyncCoreReadStateSlot(peerId: peerId(value["peer"]), threadId: (value["thread"] as? NSNumber)?.int64Value)] = SyncCoreReadStateStored(mark: UInt64(number(value["mark"])), push: value["push"] as! Bool)
            }
            self.core.showReadStates(stored, threads: action["threads"] as! Bool)
        case "readCommitEnded":
            let value = action["entry"] as! [String: Any]
            let slot = SyncCoreReadStateSlot(peerId: peerId(value["peer"]), threadId: (value["thread"] as? NSNumber)?.int64Value)
            let stored = (value["mark"] as? NSNumber).map { SyncCoreReadStateStored(mark: $0.uint64Value, push: value["push"] as! Bool) }
            self.core.readStateCommitEnded(slot, stored: stored)
        case "references":
            self.core.setPendingMessageReferences(self.references)
            self.log("references:\(self.core.historyPendingReferences === self.references)")
        case "refs":
            self.core.refsStoredChanged((action["work"] as! [Any]).map(refsWork))
        case "connected":
            break
        default:
            fatalError(op)
        }
    }
}

func observeLinkedCoreHostViews(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    let savedCap = SyncCoreHost.priorityCapMillis
    SyncCoreHost.priorityCapMillis = (input["cap"] as? NSNumber)?.uint64Value ?? 10000
    defer {
        SyncCoreHost.priorityCapMillis = savedCap
    }
    var output: [Any] = []
    try host.withAccount { account, engine in
        let run = try ViewsRun(input, host: host, account: account, engine: engine)
        defer {
            output = run.output()
            run.finish()
        }
        for action in input["actions"] as! [[String: Any]] {
            try run.run(action)
        }
    }
    return output
}
#endif
