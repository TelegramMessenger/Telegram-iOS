#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class R1aTeardownTap {
    private let lock = NSLock()
    private var lines: [String] = []
    private var trigger: (needle: String, action: () -> Void)?

    func install() {
        Logger.shared.tapTags = ["State"]
        Logger.shared.tap = { [weak self] _, line in
            self?.take(line)
        }
    }

    func remove() {
        Logger.shared.tap = nil
        Logger.shared.tapTags = []
    }

    func arm(_ needle: String, _ action: @escaping () -> Void) {
        lock.lock()
        trigger = (needle, action)
        lock.unlock()
    }

    private func take(_ line: String) {
        lock.lock()
        lines.append(line)
        var action: (() -> Void)?
        if let trigger, line.contains(trigger.needle) {
            action = trigger.action
            self.trigger = nil
        }
        lock.unlock()
        action?()
    }

    func matching(_ needle: String) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return lines.filter { $0.contains(needle) }.map { String($0.dropFirst("SyncCoreHost: ".count)) }
    }

    func clear() {
        lock.lock()
        lines = []
        lock.unlock()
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

private func r1aCloud(_ peerId: PeerId, _ id: Int32) -> MessageId {
    return MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id)
}

private func r1aHistoryEntry(_ peerId: PeerId, _ from: Int32, _ to: Int32) -> MessageHistoryHolesViewEntry {
    return MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: .range(start: r1aCloud(peerId, from), end: r1aCloud(peerId, to)), space: .everywhere, count: 10, userId: nil)
}

private func r1aLogCases(_ name: String, torn: Bool) -> Any {
    let tap = R1aTeardownTap()
    tap.install()
    defer { tap.remove() }
    let queue = Queue(name: "R1aTeardownLog")
    var core: SyncCoreHost!
    queue.sync {
        core = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
    }
    defer {
        queue.sync {
            core.tearDown()
            core = nil
        }
    }
    var result: [String: Any] = [:]
    switch name {
    case "keptAtStart":
        queue.sync {
            core.feedRefresh(.launched(held: false))
            if torn {
                tap.arm("a state is stored") { core.tearDown() }
            }
            core.startOthers()
        }
        result["start"] = tap.matching("a state is stored")
        result["refresh"] = tap.matching("SyncCoreHost: refresh ")
    case "refresh":
        queue.sync {
            core.startOthers()
            if torn {
                tap.arm("SyncCoreHost: refresh ") { core.tearDown() }
            }
            core.feedRefresh(.launched(held: false))
        }
        result["refresh"] = tap.matching("SyncCoreHost: refresh ")
    case "channelResets", "heldResets":
        let channels = [SyncCoreChannelId(501), SyncCoreChannelId(502)]
        queue.sync {
            core.launch(foreground: .single(false))
            core.startOthers()
            if torn && name == "channelResets" {
                tap.arm("waits for the first page") { core.tearDown() }
            }
            core.feedChannel(.resetAsked(channels: channels, fromAccount: false))
        }
        result["waiting"] = tap.matching("waits for the first page")
        if name == "heldResets" {
            tap.clear()
            queue.sync {
                if torn {
                    tap.arm("waits for the first page") { core.tearDown() }
                }
                core.priorityFirstPageRead(entries: [], holeAbove: true)
            }
            result["again"] = tap.matching("waits for the first page")
        }
    case "historyUnwant":
        let entry = r1aHistoryEntry(PeerId(701), 1, 5)
        queue.sync {
            core.startOthers()
            if torn {
                core.tearDown()
            }
            core.showPreloadHoles([entry])
            core.showPreloadHoles([])
        }
        if torn {
            usleep(1_600_000)
        } else {
            _ = r1aWait { !tap.matching("history unwanted").isEmpty }
        }
        queue.sync {}
        result["wanted"] = tap.matching("history wanted")
        result["unwanted"] = tap.matching("history unwanted")
    default:
        preconditionFailure()
    }
    return result
}

private func r1aForum(_ id: Int64) -> TelegramChannel {
    return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: .personal(id + 100), title: "Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func r1aAccountCase(_ name: String, torn: Bool, host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        let tap = R1aTeardownTap()
        tap.install()
        defer { tap.remove() }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("r1a-teardown-\(UUID().uuidString)")
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "R1aTeardownAccount")
        let users = [Int64(701), 702, 703, 704].map { host.fixtureUser($0) }
        let forums = [Int64(801), 802, 803, 804].map { r1aForum($0) }
        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: users + forums, update: { _, updated in updated })
            var readStates: [PeerId: [MessageId.Namespace: PeerReadState]] = [:]
            for user in users {
                readStates[user.id] = [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 5, maxOutgoingReadId: 0, maxKnownId: 5, count: 0, markedUnread: false)]
            }
            transaction.resetIncomingReadStates(readStates)
            for user in users {
                transaction.operationLogAddEntry(peerId: user.id, tag: SyncCoreOutboxTag.consumeContents.logTag, tagLocalIndex: .manual(1), tagMergedIndex: .automatic, contents: SynchronizeChatInputStateOperation(previousState: nil, threadId: nil))
            }
        })
        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost!
        queue.sync {
            impl = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            core = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            core.impl = impl
        }
        defer {
            queue.sync {
                core.tearDown()
                core = nil
                impl = nil
            }
            host.drainManager(manager)
            try? FileManager.default.removeItem(at: directory)
        }
        let cancelled = Atomic<Bool>(value: false)
        let hook: () -> Disposable = {
            return ActionDisposable {
                _ = cancelled.swap(true)
                core.tearDown()
            }
        }
        let settle: () -> Void = {
            _ = try? host.first(account.postbox.transaction { _ in true })
            queue.sync {}
        }
        let observe: (Int, () -> Int) -> Void = { first, count in
            settle()
            if torn {
                usleep(700_000)
            } else {
                _ = r1aWait { count() > first }
            }
            settle()
            result["after"] = count()
        }
        switch name {
        case "priority":
            let count = { engine.payloads("updates.getDifference").count }
            queue.sync {
                if torn {
                    tap.arm("a catch-up holds background work") { core.tearDown() }
                }
                core.launch(foreground: .single(false), connected: .single(false))
            }
            observe(0, count)
            result["hold"] = tap.matching("a catch-up holds background work")
        case "chatList":
            let count = { engine.payloads("messages.getDialogs").count }
            let holes = [Int32(30), 20].map { ChatListHolesEntry(groupId: .root, hole: ChatListHole(index: MessageIndex(id: r1aCloud(users[0].id, $0), timestamp: $0 * 10))) }
            queue.sync {
                core.startOthers()
                for hole in holes {
                    core.feedChatList(.wanted(hole: SyncCoreChatListHoleKey(hole).hole))
                }
            }
            result["before"] = r1aWait { count() >= 1 } ? count() : -1
            settle()
            queue.sync {
                if torn {
                    core.chatListInFlight(SyncCoreToken(n: 0)).set(hook())
                }
                core.feedChatList(.unwanted(hole: SyncCoreChatListHoleKey(holes[0]).hole))
            }
            observe(1, count)
        case "topicList":
            let count = { engine.payloads("messages.getForumTopics").count }
            let holes = forums.map { SyncCoreTopicListHole(peer: UInt64(bitPattern: $0.id.toInt64()), index: nil) }
            queue.sync {
                core.startOthers()
                for hole in holes {
                    core.feedTopicList(.wanted(hole: hole))
                }
            }
            result["before"] = r1aWait { count() >= 3 } ? count() : -1
            settle()
            queue.sync {
                if torn {
                    core.topicListInFlight(SyncCoreToken(n: 0)).set(hook())
                }
                core.feedTopicList(.unwanted(hole: holes[0]))
            }
            observe(3, count)
        case "readState":
            let count = { engine.payloads("messages.readHistory").count }
            let keys = users.map { SyncCoreReadStateSlot(peerId: $0.id, threadId: nil).key }
            queue.sync {
                core.startOthers()
                for key in keys {
                    core.feedReadState(.changed(key: key, mark: 5))
                }
            }
            result["before"] = r1aWait { count() >= 3 } ? count() : -1
            settle()
            queue.sync {
                if torn {
                    core.readStateInFlight(SyncCoreToken(n: 0)).set(hook())
                }
                core.feedReadState(.dropped(key: keys[0]))
            }
            observe(3, count)
        case "history":
            let count = { engine.payloads("messages.getHistory").count }
            let preload = r1aHistoryEntry(users[0].id, 1, 5)
            let view = r1aHistoryEntry(users[0].id, 6, 10)
            queue.sync {
                core.startOthers()
                core.showPreloadHoles([preload])
            }
            result["before"] = r1aWait { count() >= 1 } ? count() : -1
            settle()
            queue.sync {
                if torn {
                    tap.arm("history fill 0 cancelled") { core.tearDown() }
                }
                core.showHistoryHoles(Set([view]), pendingReferences: nil)
            }
            observe(1, count)
            result["cancel"] = tap.matching("cancelled")
        case "outbox":
            let runs = Atomic<[Int]>(value: [])
            let runner = SyncCoreOutboxRunner(pick: .all, run: { _, picked, _, _ in
                let peer = Int(picked[0].peerId.id._internalGetInt64Value())
                return Signal { _ in
                    _ = runs.modify { $0 + [peer] }
                    return ActionDisposable {
                        if torn && peer == 701 {
                            _ = cancelled.swap(true)
                            core.tearDown()
                        }
                    }
                }
            })
            let entries = users.map { SyncCoreOutboxStoredEntry(slot: SyncCoreOutboxLogSlot(tag: .consumeContents, peerId: $0.id, threadId: nil), tagLocalIndex: 1) }
            let count = { runs.with { $0.count } }
            queue.sync {
                core.startOthers()
                core.showOutboxEntries(tag: .consumeContents, entries: entries, flush: false, runner: runner)
            }
            result["before"] = r1aWait { count() >= 3 } ? count() : -1
            settle()
            queue.sync {
                core.showOutboxEntries(tag: .consumeContents, entries: Array(entries.dropFirst()), flush: false, runner: runner)
            }
            observe(3, count)
            result["peers"] = runs.with { $0 }.sorted()
        case "refs":
            let count = { tap.matching("asked").count }
            let work = users.map { user -> SyncCoreRefsWork in
                let id = user.id.toInt64()
                return SyncCoreRefsWork(identity: SyncCoreRefsIdentity(kind: 1, keyPeer: id, sourcePeer: id, sourceNamespace: Namespaces.Message.Cloud, sourceId: 1, target: 2, targetPeer: id), visible: true, source: r1aCloud(user.id, 1))
            }
            queue.sync {
                core.startOthers()
                core.refsStoredChanged(work)
            }
            result["before"] = count()
            queue.sync {
                if torn {
                    core.refsInFlight(SyncCoreToken(n: 0)).set(hook())
                }
                core.refsStoredChanged(Array(work.dropFirst()))
            }
            observe(3, count)
        default:
            preconditionFailure()
        }
        result["cancelled"] = cancelled.with { $0 }
    }
    return result
}

func observeLinkedR1aTeardown(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    let name = input["name"] as! String
    let torn = input["torn"] as! Bool
    if input["kind"] as! String == "log" {
        return r1aLogCases(name, torn: torn)
    }
    return try r1aAccountCase(name, torn: torn, host: host)
}
#endif
