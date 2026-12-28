#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func number(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func int32(_ value: Any?) -> Int32 {
    Int32(number(value))
}

private func channelPeerId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id))
}

private func data(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func reply(_ value: [String: Any]) -> ScriptedEngine.Reply {
    if let error = value["error"] as? [Any] {
        return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String)
    }
    return .value(data(value["ok"]))
}

private func update(_ value: Any) -> Api.Update {
    Api.parse(TelegramApi.Buffer(data: data(value))) as! Api.Update
}

private func updateGroup(_ value: [String: Any]) -> UpdateGroup {
    var updates: [Api.Update] {
        (value["updates"] as? [Any] ?? []).map(update)
    }
    switch value["kind"] as! String {
    case "pts":
        return .withPts(updates: updates, users: [], chats: [])
    case "qts":
        return .withQts(updates: updates, users: [], chats: [])
    case "seq":
        return .withSeq(updates: updates, seqRange: SequenceSpan(end: int32(value["end"]), count: int32(value["count"])), date: int32(value["date"]), users: [], chats: [])
    case "date":
        return .withDate(updates: updates, date: int32(value["date"]), users: [], chats: [])
    case "reset":
        return .reset(.none)
    case "updatePts":
        return .updatePts(pts: int32(value["pts"]), ptsCount: int32(value["count"]))
    case "channelPts":
        return .updateChannelPts(channelId: number(value["channel"]), pts: int32(value["pts"]), ptsCount: int32(value["count"]))
    case "local":
        return .ensurePeerHasLocalState(id: channelPeerId(number(value["channel"])))
    default:
        fatalError()
    }
}

private func channelState(_ value: Any?) -> SyncCoreChannelState? {
    guard let fields = value as? [Any] else {
        return nil
    }
    return SyncCoreChannelState(ChannelState(pts: int32(fields[0]), invalidatedPts: (fields[1] as? NSNumber)?.int32Value, synchronizedUntilMessageId: nil))
}

private final class RecordedProbe {}

private final class BoundaryRun {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    let queue = Queue(name: "LinkedCoreHostBoundary")
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("core-host-boundary-\(UUID().uuidString)")
    var impl: AccountStateManager.Impl?
    var core: SyncCoreHosting!
    private var events: [Any] = []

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
        self.queue.sync {
            let impl = AccountStateManager.Impl(queue: self.queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: self.accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: single ? .oneMachine : .core, refsSkeletons: SyncCoreRefsSkeletons())
            self.impl = impl
            self.core = impl.core!
        }
    }

    func finish() {
        self.queue.sync {
            self.core = nil
            self.impl = nil
        }
        self.host.drainManager(self.accountManager)
        try? FileManager.default.removeItem(at: self.directory)
    }

    func output() -> [Any] {
        self.events
    }

    private func transaction<T>(_ f: @escaping (Transaction) -> T) throws -> T {
        try self.host.first(self.account.postbox.transaction(f))
    }

    private func seed(_ seed: [String: Any]) throws {
        let accountPeerId = self.account.peerId
        let state = (seed["state"] as? [NSNumber])?.map { $0.int32Value } ?? [10, 1, 100, 1]
        let channelValues = seed["channels"] as? [[String: Any]] ?? []
        let channels = channelValues.map { value -> TelegramChannel in
            let id = number(value["id"])
            return TelegramChannel(id: channelPeerId(id), accessHash: .personal(id + 1000), title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        }
        try self.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: state[0], qts: state[1], date: state[2], seq: state[3]), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: channels, update: { _, updated in updated })
            for (channel, value) in zip(channels, channelValues) {
                transaction.setPeerChatState(channel.id, state: ChannelState(pts: int32(value["pts"]), invalidatedPts: (value["invalidated"] as? NSNumber)?.int32Value, synchronizedUntilMessageId: nil))
            }
        }
    }

    private func await(_ name: String, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 5.0)
        while !condition() {
            if Date() > deadline {
                self.events.append("timeout:\(name)")
                return
            }
            usleep(2000)
        }
    }

    private func storedState() throws -> [Int32] {
        try self.transaction { transaction in
            let state = (transaction.getState() as! AuthorizedAccountState).state!
            return [state.pts, state.qts, state.date, state.seq]
        }
    }

    private func recording() -> [String: Any] {
        let recorder = self.core.recorder
        let entries = recorder.entries
        let replayed: Any = recorder.replay().map { effects -> Any in
            let expected = entries.map { $0.effects.map(syncCoreRecordingValue) }
            return (effects.map { $0.map(syncCoreRecordingValue) } as NSArray).isEqual(expected as NSArray)
        } ?? NSNull()
        return [
            "recorded": recorder.recordedCount,
            "kept": entries.count,
            "handles": recorder.handleCount,
            "replayed": replayed,
            "json": try! JSONSerialization.jsonObject(with: recorder.json()!)
        ]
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
            self.events.append([method, self.engine.payloads(method).map { [UInt8]($0).map { Int($0) } }] as [Any])
        case "waitState":
            let expected = (action["state"] as! [NSNumber]).map { $0.int32Value }
            let deadline = Date(timeIntervalSinceNow: 5.0)
            while try self.storedState() != expected && Date() < deadline {
                usleep(2000)
            }
        case "state":
            self.events.append(["state", try self.storedState()] as [Any])
        case "channelState":
            let peer = channelPeerId(number(action["id"]))
            let state = try self.transaction { transaction -> [Any] in
                guard let state = transaction.getPeerChatState(peer) as? ChannelState else {
                    return []
                }
                return [state.pts, state.invalidatedPts.map { $0 as Any } ?? NSNull()]
            }
            self.events.append(["channelState", state] as [Any])
        case "sleep":
            usleep(useconds_t(number(action["ms"]) * 1000))
        default:
            self.queue.sync {
                self.perform(op, action)
            }
        }
    }

    private func perform(_ op: String, _ action: [String: Any]) {
        switch op {
        case "launch":
            self.core.launch(foreground: .single(false))
        case "startOthers":
            self.core.startOthers()
        case "push":
            self.core.pushed((action["groups"] as! [[String: Any]]).map(updateGroup))
        case "pushMany":
            for _ in 0 ..< Int(number(action["count"])) {
                self.core.pushed([.reset(.none)])
            }
        case "recording":
            self.events.append(self.recording())
        case "recordingCounts":
            var value = self.recording()
            value["json"] = (value["json"] as! [String: Any])["recorded"]!
            self.events.append(value)
        case "askResets":
            self.core.askChannelResets((action["ids"] as! [NSNumber]).map { $0.int64Value })
        case "firstPage":
            self.core.priorityFirstPageRead(entries: [], holeAbove: false)
        default:
            fatalError(op)
        }
    }
}

private func recordedValues() -> Any {
    let probe = RecordedProbe()
    let absent: Int64? = nil
    let values: [Any] = [true, UInt64.max, UInt8(7), -5, "text", absent as Any, Optional<Int32>.some(Int32.min) as Any, [UInt64(1), UInt64(2)], (3, label: "x"), SyncCoreRecordedHandle(id: 9), probe, 1.5, SyncCoreUpdateKind.other, SyncCoreUpdateKind.delete(ids: [4])]
    return values.map(syncCoreRecordingValue)
}

private func recordedMessages(_ input: [String: Any]) -> Any {
    let recorder = SyncCoreRecorder(policy: SyncCorePolicy(gapWaitMillis: UInt64(number(input["gapWaitMillis"])), kind: .notificationExtension))
    let content = RecordedProbe()
    let other = RecordedProbe()
    let message = SyncCoreMessageRecord(key: SyncCoreMessageId(peer: .channel(id: SyncCoreChannelId(id: UInt64.max)), id: UInt64(UInt32.max)), date: 0, editDate: nil, content: content)
    let edited = SyncCoreMessageRecord(key: SyncCoreMessageId(peer: .user(id: SyncCoreUserId(id: 0)), id: 0), date: UInt64(UInt32.max), editDate: 0, content: other)
    let updates = [
        SyncCoreUpdateRecord(span: nil, kind: .newMessage(message: message), content: content),
        SyncCoreUpdateRecord(span: SyncCoreSpan(last: 0, count: 0), kind: .edit(message: edited), content: other)
    ]
    let state = SyncCoreAccountState(pts: 0, qts: UInt64(UInt32.max), date: 1 << 31, seq: (1 << 31) - 1)
    recorder.recordEffects([.status(status: .idle)])
    recorder.recordInput(.answered(token: SyncCoreToken(n: 0), answer: .difference(messages: [message, edited], updates: updates, state: state, content: content)))
    recorder.recordEffects([])
    recorder.recordInput(.answered(token: SyncCoreToken(n: UInt64.max), answer: .differenceSlice(messages: [edited], updates: [], state: state, content: other)))
    recorder.recordInput(.committed(token: SyncCoreToken(n: 1), result: .applied(events: content, forcesPoll: true)))
    recorder.recordInput(.committed(token: SyncCoreToken(n: 2), result: .applied(events: nil, forcesPoll: false)))
    recorder.recordInput(.committed(token: SyncCoreToken(n: 3), result: .rejected(found: nil)))
    recorder.recordInput(.committed(token: SyncCoreToken(n: 4), result: .discarded))
    return [
        "handles": recorder.handleCount,
        "json": try! JSONSerialization.jsonObject(with: recorder.json()!)
    ] as [String: Any]
}

private func recordedChannelGroups(_ input: [String: Any]) -> Any {
    let stored = input["stored"] as! [String: Any]
    let reachable = Set((input["reachable"] as! [NSNumber]).map { $0.int64Value })
    let groups = (input["groups"] as! [[String: Any]]).map(updateGroup)
    let channels = syncCoreChannelGroups(groups, stored: { channelState(stored["\($0)"]) }, reachable: { reachable.contains($0) })
    return [
        "channels": channels.map(syncCoreRecordingValue),
        "channelIds": channels.map { group -> String in
            switch group {
            case let .updates(channel, _, _, _):
                return "\(channel.apiChannelId)"
            case let .tooLong(channel, _, _, _):
                return "\(channel.apiChannelId)"
            }
        }
    ] as [String: Any]
}

private func recordedGroups(_ input: [String: Any]) -> Any {
    let groups = (input["groups"] as! [[String: Any]]).map(updateGroup)
    return syncCoreGroups(groups).map(syncCoreRecordingValue)
}

private func recordedStates(_ input: [String: Any]) -> Any {
    (input["states"] as! [[NSNumber]]).map { fields -> Any in
        let values = fields.map { $0.int32Value }
        let state = SyncCoreAccountState(AuthorizedAccountState.State(pts: values[0], qts: values[1], date: values[2], seq: values[3]))
        let back = state.authorized
        return [syncCoreRecordingValue(state), [back.pts, back.qts, back.date, back.seq]] as [Any]
    }
}

func observeLinkedCoreHostBoundary(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as? String {
    case "values":
        return recordedValues()
    case "messages":
        return recordedMessages(input)
    case "channelGroups":
        return recordedChannelGroups(input)
    case "groups":
        return recordedGroups(input)
    case "states":
        return recordedStates(input)
    default:
        break
    }
    let savedCap = SyncCoreHost.priorityCapMillis
    SyncCoreHost.priorityCapMillis = (input["cap"] as? NSNumber)?.uint64Value ?? 10000
    defer {
        SyncCoreHost.priorityCapMillis = savedCap
    }
    var output: [Any] = []
    try host.withAccount { account, engine in
        let run = try BoundaryRun(input, host: host, account: account, engine: engine)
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
