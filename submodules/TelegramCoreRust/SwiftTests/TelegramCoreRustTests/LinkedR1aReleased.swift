#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class R1aReleasedLog {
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

    func count(_ needle: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return lines.filter { $0.contains(needle) }.count
    }
}

private final class R1aDeinitGate {
    private let entered: DispatchSemaphore
    private let resume: DispatchSemaphore

    init(entered: DispatchSemaphore, resume: DispatchSemaphore) {
        self.entered = entered
        self.resume = resume
    }

    deinit {
        entered.signal()
        _ = resume.wait(timeout: .now() + 20)
    }

    static func disposable(entered: DispatchSemaphore, resume: DispatchSemaphore) -> Disposable {
        let gate = R1aDeinitGate(entered: entered, resume: resume)
        return ActionDisposable {
            withExtendedLifetime(gate, {})
        }
    }
}

private final class R1aHostBox {
    var host: SyncCoreHost?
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

private func r1aForum(_ id: Int64) -> TelegramChannel {
    return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: .personal(id + 100), title: "Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private struct R1aEnvironment {
    let account: Account
    let engine: ScriptedEngine
    let manager: AccountManager<TelegramAccountManagerTypes>
    let queue: Queue
    let user: TelegramUser
    let forum: TelegramChannel

    func makeImpl() -> AccountStateManager.Impl {
        return AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
    }
}

private func r1aWithEnvironment(_ host: OfflineAccountCase, _ body: (R1aEnvironment) throws -> Void) throws {
    try host.withAccount { account, engine in
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("r1a-released-\(UUID().uuidString)")
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer {
            host.drainManager(manager)
            try? FileManager.default.removeItem(at: directory)
        }
        let user = host.fixtureUser(701)
        let forum = r1aForum(801)
        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [user, forum], update: { _, updated in updated })
            transaction.setPeerChatState(forum.id, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
            transaction.resetIncomingReadStates([user.id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 5, maxOutgoingReadId: 0, maxKnownId: 5, count: 0, markedUnread: false)]])
            transaction.operationLogAddEntry(peerId: user.id, tag: SyncCoreOutboxTag.consumeContents.logTag, tagLocalIndex: .manual(1), tagMergedIndex: .automatic, contents: SynchronizeChatInputStateOperation(previousState: nil, threadId: nil))
        })
        try body(R1aEnvironment(account: account, engine: engine, manager: manager, queue: Queue(name: "R1aReleased"), user: user, forum: forum))
    }
}

private func r1aTimer(_ name: String, host: OfflineAccountCase) throws -> Any {
    let savedCap = SyncCoreHost.priorityCapMillis
    let savedScale = SyncCoreHost.refreshTimeScale
    if name == "resume" {
        SyncCoreHost.priorityCapMillis = 300
    }
    if name == "refresh" {
        SyncCoreHost.refreshTimeScale = 0.001
    }
    defer {
        SyncCoreHost.priorityCapMillis = savedCap
        SyncCoreHost.refreshTimeScale = savedScale
    }
    var result: [String: Any] = [:]
    try r1aWithEnvironment(host) { env in
        let log = R1aReleasedLog()
        log.install()
        defer { log.remove() }
        let queue = env.queue
        let engine = env.engine
        var impl: AccountStateManager.Impl?
        queue.sync {
            impl = env.makeImpl()
        }
        defer {
            queue.sync {
                impl = nil
            }
        }
        let user = env.user.id
        let runs = Atomic<Int>(value: 0)
        let foreground = ValuePipe<Bool>()
        var usesImpl = true
        var prepare: (R1aHostBox) -> Void = { _ in }
        let arm: (SyncCoreHost) -> Void
        let count: () -> Int
        switch name {
        case "account":
            count = { engine.payloads("updates.getDifference").count }
            arm = { core in
                core.feed(.launched)
                for n in 0 ..< 8 {
                    core.feed(.pollInputs(token: SyncCoreToken(n: UInt64(n)), inputs: SyncCorePollInputs(stored: SyncCoreAccountState(pts: 10, qts: 1, date: 100, seq: 1), ptsTotalLimit: nil)))
                }
                for n in 0 ..< 8 {
                    core.feed(.answered(token: SyncCoreToken(n: UInt64(n)), answer: .failed(error: .transient)))
                }
            }
        case "chatList":
            count = { engine.payloads("messages.getDialogs").count }
            let entry = ChatListHolesEntry(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: user, namespace: Namespaces.Message.Cloud, id: 30), timestamp: 300)))
            arm = { core in
                core.feedChatList(.wanted(hole: SyncCoreChatListHoleKey(entry).hole))
                for n in 0 ..< 4 {
                    core.feedChatList(.answered(token: SyncCoreToken(n: UInt64(n)), answer: .failed(error: .transient)))
                }
            }
        case "history":
            count = { engine.payloads("messages.getHistory").count }
            let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: user, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: MessageId(peerId: user, namespace: Namespaces.Message.Cloud, id: 1), end: MessageId(peerId: user, namespace: Namespaces.Message.Cloud, id: 5)), space: .everywhere, count: 10, userId: nil)
            arm = { core in
                core.showHistoryHoles(Set([entry]), pendingReferences: nil)
                for n in 0 ..< 4 {
                    core.feedHistory(.answered(token: SyncCoreToken(n: UInt64(n)), answer: .failed(error: .transient)))
                }
            }
        case "topicList":
            count = { engine.payloads("messages.getForumTopics").count }
            let hole = SyncCoreTopicListHole(peer: UInt64(bitPattern: env.forum.id.toInt64()), index: nil)
            arm = { core in
                core.feedTopicList(.wanted(hole: hole))
                for n in 0 ..< 4 {
                    core.feedTopicList(.answered(token: SyncCoreToken(n: UInt64(n)), answer: .failed(error: .transient)))
                }
            }
        case "readState":
            count = { engine.payloads("messages.readHistory").count }
            let key = SyncCoreReadStateSlot(peerId: user, threadId: nil).key
            arm = { core in
                core.feedReadState(.changed(key: key, mark: 5))
                for n in 0 ..< 4 {
                    core.feedReadState(.answered(token: SyncCoreToken(n: UInt64(n)), answer: .failed(error: .transient)))
                }
            }
        case "outbox":
            count = { runs.with { $0 } }
            let runner = SyncCoreOutboxRunner(pick: .all, run: { _, _, _, _ in
                _ = runs.modify { $0 + 1 }
                return .never()
            })
            let entry = SyncCoreOutboxStoredEntry(slot: SyncCoreOutboxLogSlot(tag: .consumeContents, peerId: user, threadId: nil), tagLocalIndex: 1)
            arm = { core in
                core.showOutboxEntries(tag: .consumeContents, entries: [entry], flush: false, runner: runner)
                for n in 0 ..< 4 {
                    core.feedOutbox(.answered(token: SyncCoreToken(n: UInt64(n)), answer: .failed(error: .transient)))
                }
            }
        case "counters":
            count = { engine.payloads("messages.getPeerDialogs").count }
            let key = MessageCounterKey(peerId: user, threadId: nil, kind: .mention)
            arm = { core in
                core.feedCounters(.visible(keys: [key.syncCoreKey]))
            }
        case "channel":
            count = { engine.payloads("messages.getPeerDialogs").count + engine.payloads("updates.getChannelDifference").count }
            let channel = SyncCoreChannelId(env.forum.id.id._internalGetInt64Value())
            arm = { core in
                core.feedChannel(.resetAsked(channels: [channel], fromAccount: false))
                for n in 0 ..< 6 {
                    let token = SyncCoreToken(n: UInt64(n))
                    core.feedChannel(.stateRead(token: token, stored: SyncCoreChannelState(pts: 10, invalidated: nil)))
                    core.feedChannel(.answered(token: token, request: .dialog(channel: channel), answer: .failed(error: .transient)))
                }
            }
        case "refs":
            usesImpl = false
            count = { log.count("asked") }
            let id = user.toInt64()
            let work = SyncCoreRefsWork(identity: SyncCoreRefsIdentity(kind: 1, keyPeer: id, sourcePeer: id, sourceNamespace: Namespaces.Message.Cloud, sourceId: 1, target: 2, targetPeer: id), visible: true, source: MessageId(peerId: user, namespace: Namespaces.Message.Cloud, id: 1))
            arm = { core in
                core.refsStoredChanged([work])
                for n in 0 ..< 4 {
                    core.feedRefs(.answered(token: SyncCoreToken(n: UInt64(n)), answer: .failed(error: .transient)))
                }
            }
        case "refresh":
            usesImpl = false
            count = { log.count("SyncCoreHost: refresh ") }
            arm = { core in
                core.feedRefresh(.launched(held: false))
            }
        case "resume":
            usesImpl = false
            count = { log.count("SyncCoreHost: refresh ") }
            prepare = { box in
                let released = log.count("released by the 10 s cap")
                queue.sync {
                    box.host!.enableRefresh()
                    box.host!.launch(foreground: foreground.signal(), connected: .single(true))
                    foreground.putNext(false)
                }
                _ = r1aWait { log.count("released by the 10 s cap") > released }
            }
            arm = { core in
                foreground.putNext(true)
                for n in 0 ..< 8 {
                    core.feedRefresh(.answered(token: SyncCoreToken(n: UInt64(n)), next: nil))
                }
            }
        default:
            preconditionFailure()
        }
        let make: () -> R1aHostBox = {
            let box = R1aHostBox()
            queue.sync {
                box.host = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
                box.host!.startOthers()
            }
            prepare(box)
            return box
        }

        let live = make()
        var base = 0
        queue.sync {
            base = count()
            arm(live.host!)
            if !usesImpl {
                base = count()
            }
            if usesImpl {
                live.host!.impl = impl
            }
        }
        result["live"] = r1aWait { count() > base }
        queue.sync {
            live.host!.tearDown()
            live.host = nil
        }

        let released = make()
        weak var weakHost: SyncCoreHost?
        queue.sync {
            weakHost = released.host
        }
        let entered = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        var gated = false
        queue.sync {
            arm(released.host!)
            base = count()
            if usesImpl {
                released.host!.impl = impl
            }
            released.host!.countersInFlight(SyncCoreToken(n: 900)).set(R1aDeinitGate.disposable(entered: entered, resume: resume))
            DispatchQueue.global().async {
                released.host = nil
                done.signal()
            }
            gated = entered.wait(timeout: .now() + 20) == .success
        }
        usleep(900_000)
        queue.sync {}
        result["gated"] = gated
        result["gone"] = weakHost == nil
        result["released"] = count() - base
        resume.signal()
        _ = done.wait(timeout: .now() + 20)
    }
    return result
}

private func r1aCounterStats(host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try r1aWithEnvironment(host) { env in
        let queue = env.queue
        let key = MessageCounterKey(peerId: env.user.id, threadId: nil, kind: .mention)
        try host.first(env.account.postbox.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 5, count: 1, confirmed: false, answerMessageIds: [])
        })
        var impl: AccountStateManager.Impl?
        weak var weakHost: SyncCoreHost?
        queue.sync {
            impl = env.makeImpl()
            let core = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            weakHost = core
            core.impl = impl
            core.startOthers()
            core.showMessageCounters(context: 1, keys: Set([key]))
        }
        result["gone"] = weakHost == nil
        let viewKey = PostboxViewKey.messageCounterStats(keys: Set([key]))
        let view = try host.first(env.account.postbox.combinedView(keys: [viewKey]))
        result["confirmed"] = (view.views[viewKey] as? MessageCounterStatsView)?.stats[key]?.confirmed
        queue.sync {}
        usleep(700_000)
        result["asked"] = env.engine.payloads("messages.getPeerDialogs").count
        queue.sync {
            impl = nil
        }
    }
    return result
}

private func r1aCounterCommit(host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try r1aWithEnvironment(host) { env in
        let queue = env.queue
        let key = MessageCounterKey(peerId: env.user.id, threadId: nil, kind: .mention)
        var impl: AccountStateManager.Impl?
        queue.sync {
            impl = env.makeImpl()
        }
        for (name, release) in [("held", false), ("released", true)] {
            let completed = Atomic<Int>(value: 0)
            let box = R1aHostBox()
            weak var weakHost: SyncCoreHost?
            queue.sync {
                box.host = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
                weakHost = box.host
                box.host!.fillMessageCounter(key: key, range: 1 ... 5, completion: {
                    _ = completed.modify { $0 + 1 }
                })
            }
            let hold = DispatchSemaphore(value: 0)
            queue.async {
                _ = hold.wait(timeout: .now() + 20)
            }
            let plan = SyncCoreCountersPlan.filled(key: key.syncCoreKey, lo: 1, hi: 5, content: SyncCoreCountersAnswerBox(.fill(nil)))
            impl!.syncCoreCountersCommit(box.host!, token: SyncCoreToken(n: 100), plan: plan)
            if release {
                box.host = nil
            }
            hold.signal()
            queue.sync {}
            result[name] = ["completed": completed.with { $0 }, "gone": weakHost == nil] as [String: Any]
            queue.sync {
                box.host = nil
            }
        }
        queue.sync {
            impl = nil
        }
    }
    return result
}

private func r1aAccountReset(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try r1aWithEnvironment(host) { env in
        let queue = env.queue
        let account = env.account
        let answerGate = DispatchGroup()
        answerGate.enter()
        for (method, replies) in input["replies"] as! [String: [[NSNumber]]] {
            env.engine.enqueue(method, replies.enumerated().map { index, bytes in
                let data = Data(bytes.map { $0.uint8Value })
                if method == "messages.getPinnedDialogs" && index == 0 {
                    return .after(answerGate, delay: .milliseconds(0), data)
                }
                return .value(data)
            })
        }
        var impl: AccountStateManager.Impl? = nil
        var core: SyncCoreHost? = nil
        weak var weakImpl: AccountStateManager.Impl?
        let entered = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        queue.sync {
            impl = env.makeImpl()
            weakImpl = impl
            core = impl!.core as? SyncCoreHost
            core!.startOthers()
            core!.chatListInFlight(SyncCoreToken(n: 900)).set(ActionDisposable {
                entered.signal()
                _ = resume.wait(timeout: .now() + 20)
            })
            impl!.syncCoreResetAccount(core!, token: SyncCoreToken(n: 901), pts: 40)
        }
        result["sent"] = r1aWait { !env.engine.payloads("messages.getPinnedDialogs").isEmpty }
        DispatchQueue.global().async {
            impl = nil
            done.signal()
        }
        result["gated"] = entered.wait(timeout: .now() + 20) == .success
        result["gone"] = weakImpl == nil
        answerGate.leave()
        let pts: () -> Int32 = {
            let value = try? host.first(account.postbox.transaction { transaction -> Int32 in
                (transaction.getState() as? AuthorizedAccountState)?.state?.pts ?? -1
            })
            return value ?? -1
        }
        _ = r1aWait { pts() == 40 }
        usleep(500_000)
        queue.sync {}
        result["pts"] = Int(pts())
        resume.signal()
        _ = done.wait(timeout: .now() + 20)
        queue.sync {
            core = nil
        }
    }
    return result
}

func observeLinkedR1aReleased(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "timer":
        return try r1aTimer(input["name"] as! String, host: host)
    case "counterStats":
        return try r1aCounterStats(host: host)
    case "counterCommit":
        return try r1aCounterCommit(host: host)
    case "accountReset":
        return try r1aAccountReset(input, host: host)
    default:
        preconditionFailure()
    }
}
#endif
