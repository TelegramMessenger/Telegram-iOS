#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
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

private func refreshEntry(_ name: String) -> SyncCoreRefreshEntry {
    switch name {
    case "appConfiguration":
        return .appConfiguration
    case "termsOfService":
        return .termsOfService
    case "promoData":
        return .promoData
    case "recentReactions":
        return .recentReactions
    case "availableReactions":
        return .availableReactions
    default:
        fatalError(name)
    }
}

private func outboxTag(_ name: String) -> SyncCoreOutboxTag {
    switch name {
    case "savedGifs":
        return .savedGifs
    case "installedStickers":
        return .installedStickers
    case "appLog":
        return .appLog
    case "drafts":
        return .drafts
    default:
        fatalError(name)
    }
}

private func counterKind(_ value: Any?) -> MessageCounterKind {
    MessageCounterKind(rawValue: Int32(number(value)))
}

private func counterKey(_ value: Any?) -> MessageCounterKey {
    let fields = value as! [Any]
    return MessageCounterKey(peerId: peerId([fields[0], fields[1]]), threadId: fields.count > 3 ? number(fields[3]) : nil, kind: counterKind(fields[2]))
}

private func channel(_ value: [String: Any]) -> TelegramChannel {
    let id = peerId(value["peer"])
    let isForum = value["forum"] != nil
    return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 1000), title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: isForum ? .group(TelegramChannelGroupInfo(flags: [])) : .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: isForum ? [.isForum] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private final class ServicesRun {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    let queue = Queue(name: "LinkedCoreHostServices")
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("core-host-services-\(UUID().uuidString)")
    var impl: AccountStateManager.Impl?
    var core: SyncCoreHosting!
    private let events = Atomic<[Any]>(value: [])
    private let outcomes: Atomic<[String]>
    private let clock = Atomic<Double>(value: 0.0)
    private let foreground = ValuePromise<Bool>(false, ignoreRepeated: false)
    private let connected: ValuePromise<Bool>

    init(_ input: [String: Any], host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws {
        self.host = host
        self.account = account
        self.engine = engine
        self.outcomes = Atomic(value: input["outcomes"] as? [String] ?? [])
        self.connected = ValuePromise<Bool>(input["connected"] as? Bool ?? true, ignoreRepeated: false)
        account.network.shouldKeepConnection.set(.single(true))
        self.accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: self.directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map(reply))
        }
        try self.seed(input["seed"] as? [String: Any] ?? [:])
        let clock = self.clock
        SyncCoreHost.refreshClock = { CFAbsoluteTimeGetCurrent() + clock.with { $0 } }
        let single = input["single"] as! Bool
        let early = input["early"] as? [[String: Any]] ?? []
        let isExtension = input["extension"] as? Bool ?? false
        self.queue.sync {
            let impl = AccountStateManager.Impl(queue: self.queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: self.accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: single ? .oneMachine : .core, refsSkeletons: SyncCoreRefsSkeletons())
            self.impl = impl
            if isExtension {
                let core: SyncCoreHosting = single ? SyncCoreHost2(queue: self.queue, gapWaitTimeout: 0.05, kind: .notificationExtension) : SyncCoreHost(queue: self.queue, gapWaitTimeout: 0.05, kind: .notificationExtension)
                core.impl = impl
                self.core = core
            } else {
                self.core = impl.core!
            }
            for action in early {
                self.perform(action["op"] as! String, action)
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
        let channelValues = seed["channels"] as? [[String: Any]] ?? []
        let channels = channelValues.map(channel)
        let invalidated = channelValues.filter { $0["owed"] != nil }.map { value in
            AuthorizedAccountState.InvalidatedChannel(peerId: peerId(value["peer"]), pts: (value["pts"] as? NSNumber)?.int32Value, validityMarker: number(value["owed"]))
        }
        let log = seed["log"] as? [[String: Any]] ?? []
        let counterHoles = (seed["counterHoles"] as? [[String: Any]] ?? []).map { value in
            (key: counterKey(value["key"]), upper: Int32(number(value["upper"])), count: Int32(number(value["count"])))
        }
        let readAllLog = (seed["readAllLog"] as? [[String: Any]] ?? []).map { value in
            (peer: peerId(value["peer"]), maxId: Int32(number(value["maxId"])), version: Int32(number(value["version"])))
        }
        try self.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: invalidated))
            updatePeersCustom(transaction: transaction, peers: users + channels, update: { _, updated in updated })
            for (channel, value) in zip(channels, channelValues) {
                if let pts = (value["pts"] as? NSNumber)?.int32Value {
                    transaction.setPeerChatState(channel.id, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                }
            }
            for hole in counterHoles {
                transaction.resetMessageCounter(hole.key, holeUpperBound: hole.upper, count: hole.count, confirmed: false, answerMessageIds: [])
            }
            for entry in readAllLog {
                transaction.operationLogAddEntry(peerId: entry.peer, tag: OperationLogTags.SynchronizeMarkAllUnseenReactions, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeMarkAllUnseenReactionsOperation(threadId: nil, maxId: entry.maxId, counterVersion: entry.version))
            }
            for entry in log {
                let peer = peerId(entry["peer"])
                for _ in 0 ..< Int(number(entry["count"])) {
                    transaction.operationLogAddEntry(peerId: peer, tag: outboxTag(entry["tag"] as! String).logTag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeSavedGifsOperation(content: .sync))
                }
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

    private func runner(_ pick: String) -> SyncCoreOutboxRunner {
        let value: SyncCoreOutboxPick
        switch pick {
        case "oldest":
            value = .oldest
        case "all":
            value = .all
        case "batch":
            value = .batch(2)
        default:
            value = .newest
        }
        return SyncCoreOutboxRunner(pick: value, run: { [weak self] _, entries, _, attempt in
            guard let self else {
                return .never()
            }
            self.log("run:\(entries.map { $0.tagLocalIndex })")
            var outcome = "ok"
            let _ = self.outcomes.modify { current in
                var current = current
                if !current.isEmpty {
                    outcome = current.removeFirst()
                }
                return current
            }
            switch outcome {
            case "definite", "transient":
                let error = outcome == "definite" ? MTRpcError(errorCode: 400, errorDescription: "REFUSED")! : MTRpcError(errorCode: 500, errorDescription: "INTERNAL")!
                return attempt.send(Signal<Void, MTRpcError>.fail(error), logTag: "LinkedCoreHostServices", describe: { "outbox" })
                |> `catch` { _ -> Signal<Void, NoError> in
                    return .complete()
                }
            case "hang":
                return Signal { _ in
                    return ActionDisposable { [weak self] in
                        self?.log("cancelled")
                    }
                }
            default:
                return .complete()
            }
        })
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
            let count = (action["count"] as? NSNumber)?.intValue ?? 1
            self.await(event) { self.events.with { $0.filter { ($0 as? String) == event }.count >= count } }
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
            } else {
                self.log("settled")
            }
        case "logCount":
            let peer = peerId(action["peer"])
            let tag = outboxTag(action["tag"] as! String).logTag
            let indices = try self.transaction { transaction -> [Int32] in
                var result: [Int32] = []
                transaction.operationLogEnumerateEntries(peerId: peer, tag: tag, { entry in
                    result.append(entry.tagLocalIndex)
                    return true
                })
                return result
            }
            self.log(["log", indices] as [Any])
        case "channelState":
            let peer = peerId(action["peer"])
            let pts = try self.transaction { transaction -> Int32 in
                (transaction.getPeerChatState(peer) as? ChannelState)?.pts ?? -1
            }
            self.log("channelPts:\(pts)")
        case "mark":
            self.log("mark:\(action["name"] as! String)")
        default:
            self.sync {
                self.perform(op, action)
            }
        }
    }

    private func perform(_ op: String, _ action: [String: Any]) {
        var id: Int {
            Int(number(action["id"]))
        }
        switch op {
        case "launch":
            self.core.launch(foreground: self.foreground.get(), connected: self.connected.get())
        case "connected":
            self.connected.set(action["value"] as! Bool)
        case "foreground":
            self.foreground.set(action["value"] as! Bool)
        case "startOthers":
            self.core.startOthers()
        case "stop":
            self.core.tearDown()
        case "priority":
            self.log("held:\(self.core.priorityHeld) phase:\(self.core.priorityPhase) caps:\(self.core.priorityCapReleases)")
        case "refresh":
            self.impl!.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: Set((action["entries"] as! [String]).map(refreshEntry))))
        case "refreshDue":
            self.impl!.refreshDue(refreshEntry(action["entry"] as! String))
        case "advance":
            let _ = self.clock.modify { $0 + Double(number(action["seconds"])) }
        case "pushed":
            let groups = (action["groups"] as! [[String: Any]]).map { value -> UpdateGroup in
                if value["kind"] as! String == "reset" {
                    return .reset(.none)
                }
                return .updateChannelPts(channelId: number(value["channel"]), pts: Int32(number(value["pts"])), ptsCount: Int32(number(value["count"])))
            }
            self.core.pushed(groups)
        case "askResets":
            var tops: [Int64: SyncCoreChannelTop] = [:]
            for value in action["tops"] as? [[String: Any]] ?? [] {
                tops[number(value["id"])] = SyncCoreChannelTop(id: Int32(number(value["message"])), date: Int32(number(value["date"])), stored: false)
            }
            self.core.askChannelResets((action["ids"] as! [NSNumber]).map { $0.int64Value }, tops: tops)
        case "owed":
            self.core.askOwedChannelResets((action["ids"] as! [NSNumber]).map { $0.int64Value })
        case "resetNow":
            self.core.resetChannelsNow((action["ids"] as! [NSNumber]).map { $0.int64Value })
        case "outbox":
            let tag = outboxTag(action["tag"] as! String)
            let peer = peerId(action["peer"])
            let thread = (action["thread"] as? NSNumber)?.int64Value
            let entries = (action["entries"] as! [[String: Any]]).map { value in
                SyncCoreOutboxStoredEntry(slot: SyncCoreOutboxLogSlot(tag: tag, peerId: peer, threadId: thread), tagLocalIndex: Int32(number(value["index"])), pull: value["pull"] != nil)
            }
            self.core.showOutboxEntries(tag: tag, entries: entries, flush: action["flush"] != nil, runner: self.runner(action["pick"] as? String ?? "newest"))
        case "stopOutbox":
            self.core.stopOutbox(tag: outboxTag(action["tag"] as! String))
        case "counters":
            self.core.showMessageCounters(context: id, keys: Set((action["keys"] as! [Any]).map(counterKey)))
        case "fill":
            let name = "filled:\(id)"
            let range = action["range"] as! [NSNumber]
            self.core.fillMessageCounter(key: counterKey(action["key"]), range: range[0].int32Value ... range[1].int32Value, completion: { [weak self] in
                self?.log(name)
            })
        case "readAlls":
            var stored: [MessageCounterKey: MessageCounterStoredReadAll] = [:]
            for value in action["entries"] as! [[String: Any]] {
                stored[counterKey(value["key"])] = MessageCounterStoredReadAll(tagLocalIndex: Int32(number(value["index"])), version: (value["version"] as? NSNumber)?.int32Value)
            }
            self.core.showStoredReadAlls(kind: counterKind(action["kind"]), stored: stored)
        default:
            fatalError(op)
        }
    }
}

func observeLinkedCoreHostServices(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    let savedCap = SyncCoreHost.priorityCapMillis
    let savedScale = SyncCoreHost.refreshTimeScale
    let savedClock = SyncCoreHost.refreshClock
    SyncCoreHost.priorityCapMillis = (input["cap"] as? NSNumber)?.uint64Value ?? 10000
    SyncCoreHost.refreshTimeScale = input["refreshScale"] as? Double ?? 1.0
    defer {
        SyncCoreHost.priorityCapMillis = savedCap
        SyncCoreHost.refreshTimeScale = savedScale
        SyncCoreHost.refreshClock = savedClock
    }
    var output: [Any] = []
    try host.withAccount { account, engine in
        let run = try ServicesRun(input, host: host, account: account, engine: engine)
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
