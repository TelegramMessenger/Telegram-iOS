#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias TallyFields = [String: Any]

private func tallyRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func tallyField<T>(_ input: TallyFields, _ key: String) throws -> T {
    try tallyRequire(input[key] as? T)
}

private func tallyKind(_ name: String) throws -> MessageCounterKind {
    switch name {
    case "mention": return .mention
    case "reaction": return .reaction
    case "poll": return .pollVote
    default: throw CocoaError(.featureUnsupported)
    }
}

private func tallyKey(_ raw: [Any]) throws -> MessageCounterKey {
    MessageCounterKey(peerId: PeerId(try tallyRequire(raw[0] as? Int64)), threadId: raw[1] as? Int64,
        kind: try tallyKind(try tallyRequire(raw[2] as? String)))
}

private func tallyKeys(_ input: TallyFields) throws -> [MessageCounterKey] {
    let raw: [[Any]] = try tallyField(input, "keys")
    return try raw.map(tallyKey)
}

private func tallyChannel(_ id: Int64, forum: Bool) -> TelegramChannel {
    TelegramChannel(id: PeerId(id), accessHash: .personal(77), title: "Group", username: nil, photo: [], creationDate: 1,
        version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: forum ? [.isForum] : [],
        restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
        nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
        linkedMonoforumId: nil)
}

private func tallyRun(_ seconds: Double) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}

private func tallyWait(_ seconds: Double, _ ready: () throws -> Bool) throws -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while true {
        if try ready() { return true }
        if Date() >= deadline { return false }
        tallyRun(0.02)
    }
}

func observeLinkedViewingCounters(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [TallyFields] = try tallyField(input, "steps")
    let replies: [String: [Any]] = try tallyField(input, "replies")
    let methods: [String] = try tallyField(input, "methods")
    var result: TallyFields = [:]
    try host.withAccount { account, engine in
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try tallyRequire(value as? [UInt8])))
            })
        }
        let queue = Queue()
        var registry: MessageCounterConfirmations? = MessageCounterConfirmations(queue: queue, postbox: account.postbox,
            network: account.network, accountPeerId: account.peerId)
        var managers: [AccountStateManager] = []
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("tally-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false,
            useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in },
                resolve: { current, _ in current }, finishInitialization: {}))
        var marked = CFAbsoluteTimeGetCurrent()
        let transaction: (@escaping (Transaction) throws -> Any) throws -> Any = { body in
            let wrapped: Signal<Result<Any, Error>, NoError> = account.postbox.transaction { transaction in
                Result { try body(transaction) }
            }
            return try host.first(wrapped).get()
        }
        let stats: ([MessageCounterKey]) throws -> [Any] = { keys in
            try tallyRequire(transaction { transaction in
                keys.map { key -> Any in
                    transaction.getMessageCounterStats(key).map { [$0.count, $0.confirmed] as [Any] } ?? NSNull()
                }
            } as? [Any])
        }
        let show: (Int, [MessageCounterKey]) -> Void = { context, keys in
            registry?.update(context: context, keys: Set(keys))
            queue.sync {}
        }
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try tallyField(step, "op")
            switch operation {
            case "peers":
                let users: [Int64] = try tallyField(step, "users")
                let forums: [Int64] = step["forums"] as? [Int64] ?? []
                let groups: [Int64] = step["groups"] as? [Int64] ?? []
                let peers = users.map { host.fixtureUser($0) as Peer } + forums.map { tallyChannel($0, forum: true) as Peer }
                    + groups.map { tallyChannel($0, forum: false) as Peer }
                return try transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                    return NSNull()
                }
            case "show":
                show(try tallyField(step, "context"), try tallyKeys(step))
                return NSNull()
            case "stream":
                let context: Int = try tallyField(step, "context")
                let method: String = try tallyField(step, "method")
                let keys = try tallyKeys(step)
                var shown: [MessageCounterKey] = []
                var seen = 0
                for key in keys {
                    seen = engine.payloads(method).count
                    shown.append(key)
                    show(context, shown)
                    tallyRun(0.2)
                }
                return seen > 0
            case "await":
                let method: String = try tallyField(step, "method")
                let count: Int = try tallyField(step, "count")
                return try tallyWait(25) { engine.payloads(method).count >= count }
            case "idle":
                let method: String = try tallyField(step, "method")
                tallyRun(try tallyField(step, "seconds"))
                return engine.payloads(method).count
            case "awaitStats":
                let keys = try tallyKeys(step)
                let expected: [Any] = try tallyField(step, "stats")
                let reached = try tallyWait(25) { try NSArray(array: stats(keys)).isEqual(to: expected) }
                tallyRun(0.3)
                return reached ? expected : try stats(keys)
            case "stats":
                return try stats(try tallyKeys(step))
            case "unconfirm":
                let keys = try tallyKeys(step)
                marked = CFAbsoluteTimeGetCurrent()
                return try transaction { transaction in
                    for key in keys {
                        let count = transaction.getMessageCounterStats(key)?.count ?? 0
                        transaction.resetMessageCounter(key, holeUpperBound: 1, count: count, confirmed: false, answerMessageIds: [])
                    }
                    return NSNull()
                }
            case "waited":
                let least: Double = try tallyField(step, "least")
                let most: Double = try tallyField(step, "most")
                let elapsed = CFAbsoluteTimeGetCurrent() - marked
                return elapsed >= least && elapsed <= most ? "in range" : "\(elapsed)"
            case "drop":
                queue.sync {
                    registry = nil
                }
                return NSNull()
            case "route":
                let keys = Set(try tallyKeys(step))
                let variant: String = try tallyField(step, "variant")
                var manager: AccountStateManager?
                if variant != "none" {
                    let chosen: LeanSyncCoreVariant = variant == "core" ? .core : variant == "one" ? .oneMachine : .old
                    let created = AccountStateManager(accountPeerId: account.peerId, accountManager: accounts,
                        postbox: account.postbox, network: account.network, callSessionManager: nil,
                        shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil,
                        auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: chosen)
                    managers.append(created)
                    manager = created
                }
                var registered: [[Any]] = []
                routeVisibleMessageCounters(stateManager: manager, context: try tallyField(step, "context"), keys: keys, registry: { context, routed in
                    registered.append([context, routed.map { $0.peerId.toInt64() }.sorted()])
                })
                tallyRun(0.2)
                return registered
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { [UInt8]($0) } as Any) })
        queue.sync {
            registry = nil
        }
    }
    return result
}
#endif
