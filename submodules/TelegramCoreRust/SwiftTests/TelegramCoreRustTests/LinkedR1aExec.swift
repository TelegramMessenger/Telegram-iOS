#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class R1aExecLog {
    private let lock = NSLock()
    private var lines: [String] = []

    func install() {
        Logger.shared.tapTags = ["State"]
        Logger.shared.tap = { [weak self] _, line in
            guard let self else {
                return
            }
            self.lock.lock()
            self.lines.append(line)
            self.lock.unlock()
        }
    }

    func remove() {
        Logger.shared.tap = nil
        Logger.shared.tapTags = []
    }

    func matching(_ needle: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines.filter { $0.contains(needle) }.map { String($0.dropFirst("SyncCoreHost: ".count)) }
    }
}

private func r1aWait(_ condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: 20)
    while Date() < deadline {
        if condition() {
            return true
        }
        usleep(5000)
    }
    return condition()
}

private func r1aWithHost(_ host: OfflineAccountCase, queue: Queue, _ body: (Account, ScriptedEngine, AccountStateManager.Impl, SyncCoreHost) throws -> Void) throws {
    try host.withAccount { account, engine in
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("r1a-exec-\(UUID().uuidString)")
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
        })
        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost?
        queue.sync {
            impl = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            core = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            core!.impl = impl
        }
        defer {
            queue.sync {
                core!.tearDown()
                core = nil
                impl = nil
            }
            host.drainManager(manager)
            try? FileManager.default.removeItem(at: directory)
        }
        try body(account, engine, impl!, core!)
    }
}

private func r1aSecretPush(host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    let queue = Queue(name: "R1aSecretPush")
    try r1aWithHost(host, queue: queue) { account, engine, _, core in
        let log = R1aExecLog()
        log.install()
        defer { log.remove() }
        let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(9))
        let regular = host.fixtureUser(701)
        try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [regular], update: { _, updated in updated })
            transaction.updatePeersInternal([host.fixtureUser(secretId.toInt64())], update: { _, updated in updated })
            transaction.resetIncomingReadStates([secretId: [Namespaces.Message.SecretIncoming: .indexBased(maxIncomingReadIndex: MessageIndex(id: MessageId(peerId: secretId, namespace: Namespaces.Message.SecretIncoming, id: 3), timestamp: 1000), maxOutgoingReadIndex: MessageIndex.lowerBound(peerId: secretId), count: 0, markedUnread: false)]])
        })
        queue.sync {
            core.startOthers()
            core.feedReadState(.changed(key: SyncCoreReadStateSlot(peerId: secretId, threadId: nil).key, mark: 1000))
        }
        usleep(1_000_000)
        result["sentToAUser"] = engine.payloads("messages.readEncryptedHistory").count
        try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [TelegramSecretChat(id: secretId, creationDate: 1, regularPeerId: regular.id, accessHash: 5, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)], update: { _, updated in updated })
        })
        _ = r1aWait { !engine.payloads("messages.readEncryptedHistory").isEmpty }
        result["sent"] = engine.payloads("messages.readEncryptedHistory").map { $0.map { Int($0) } }
    }
    return result
}

private func r1aOutboxCompletion(host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    let queue = Postbox.sharedQueue
    try r1aWithHost(host, queue: queue) { account, _, _, core in
        let user = host.fixtureUser(701)
        try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
            transaction.operationLogAddEntry(peerId: user.id, tag: SyncCoreOutboxTag.consumeContents.logTag, tagLocalIndex: .manual(1), tagMergedIndex: .automatic, contents: SynchronizeChatInputStateOperation(previousState: nil, threadId: nil))
        })
        let stored: () throws -> [Int] = {
            try host.first(account.postbox.transaction { transaction -> [Int] in
                var indices: [Int] = []
                transaction.operationLogEnumerateEntries(peerId: user.id, tag: SyncCoreOutboxTag.consumeContents.logTag, { entry in
                    indices.append(Int(entry.tagLocalIndex))
                    return true
                })
                return indices
            })
        }
        let runs = Atomic<Int>(value: 0)
        let runner = SyncCoreOutboxRunner(pick: .all, run: { _, _, _, attempt in
            if runs.modify({ $0 + 1 }) > 1 {
                return .complete()
            }
            return Signal { subscriber in
                let send = attempt.send(Signal<Void, MTRpcError>.fail(MTRpcError(errorCode: 500, errorDescription: "INTERNAL")), logTag: "Test", describe: { "r1a" }).start()
                subscriber.putCompletion()
                return send
            }
        })
        queue.sync {
            core.startOthers()
            core.showOutboxEntries(tag: .consumeContents, entries: [SyncCoreOutboxStoredEntry(slot: SyncCoreOutboxLogSlot(tag: .consumeContents, peerId: user.id, threadId: nil), tagLocalIndex: 1)], flush: false, runner: runner)
            result["inline"] = runs.with { $0 }
        }
        result["keptAfterTheFailure"] = try stored()
        result["ran"] = r1aWait { runs.with { $0 } == 2 }
        _ = r1aWait { (try? stored())?.isEmpty == true }
        result["keptAfterTheRetry"] = try stored()
        queue.sync {}
        result["runs"] = runs.with { $0 }
    }
    return result
}

private func r1aHistoryGuard(_ negativeCandidate: Bool, host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    let queue = Queue(name: "R1aHistoryGuard")
    let savedWrites = ProvedHistoryWrites.current
    ProvedHistoryWrites.set(.lean)
    defer {
        ProvedHistoryWrites.set(savedWrites)
    }
    try r1aWithHost(host, queue: queue) { account, _, impl, core in
        let log = R1aExecLog()
        log.install()
        defer { log.remove() }
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(901))
        let channel = TelegramChannel(id: peerId, accessHash: .personal(42), title: "Chan", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        let feedMark = try host.first(account.postbox.transaction { transaction -> ForeignFeedMark in
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
            transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 30)
            return ForeignFeedMark(transaction: transaction, peerId: peerId)
        })
        let viewEntry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), end: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 20)), space: .everywhere, count: 20, userId: nil)
        let answer = HistoryFillAnswer(storeMessages: [], parsedPeers: AccumulatedPeers(), ids: [12], fullIds: [], serverCount: nil, serverOffsetIdOffset: nil, serverInexact: false, responseTopics: [], channelPts: nil)
        let box = SyncCoreHistoryPageBox(viewEntry: viewEntry, source: .network(account.network), peer: channel, peerInput: .direct(peerId: peerId, threadId: nil), namespace: Namespaces.Message.Cloud, answer: answer, filledRange: 0 ... 20, strictFilledIndices: IndexSet(integersIn: 0 ... 20), reconciles: true, sentAt: FetchedAnswerAge.now(), answeredAt: FetchedAnswerAge.now(), gapEpoch: 0, holeSequence: Int64.max, feedMark: feedMark, knownTopId: 25, invalidatedPtsAtSend: nil, channelGapsAtSend: 0, newestAtSend: nil)
        box.candidates = negativeCandidate ? [MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: -5)] : []
        let ended = DispatchSemaphore(value: 0)
        queue.sync {
            core.startOthers()
            core.whenHistoryFillEnded(viewEntry) {
                ended.signal()
            }
            impl.syncCoreHistoryCommit(core, token: SyncCoreToken(n: 1), plan: SyncCoreHistoryHostPlan(entry: syncCoreHistoryEntry(viewEntry, space: 0), content: box, closed: SyncCoreHistoryIdRange(lo: 0, hi: 20), gone: []))
        }
        result["ended"] = ended.wait(timeout: .now() + 20) == .success
        result["holes"] = try host.first(account.postbox.transaction { transaction -> [[Int]] in
            transaction.getHoles(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, in: 1 ... 30).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
        })
        result["refused"] = log.matching("guard refused")
    }
    return result
}

private func r1aSkeletonRace() -> Any {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(701))
    let ids = (1 ... 200).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32($0)) }
    let references = PendingMessageReferences()
    let skeletons = SyncCoreRefsSkeletons()
    skeletons.setReferences(references)
    var loading = Set<Int>()
    var left = Set<Int>()
    for _ in 0 ..< 50 {
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            skeletons.register(Set(ids))
        }
        loading.insert(ids.filter { references.hasLoadingReferences(messageId: $0) }.count)
        skeletons.release(Set(ids))
        left.insert(ids.filter { references.hasLoadingReferences(messageId: $0) }.count)
    }
    return ["loading": loading.sorted(), "left": left.sorted()]
}

func observeLinkedR1aExec(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "secretPush":
        return try r1aSecretPush(host: host)
    case "outboxCompletion":
        return try r1aOutboxCompletion(host: host)
    case "historyGuard":
        return try r1aHistoryGuard(input["negativeCandidate"] as! Bool, host: host)
    case "skeletonRace":
        return r1aSkeletonRace()
    default:
        preconditionFailure()
    }
}
#endif
