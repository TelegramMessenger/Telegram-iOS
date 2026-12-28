#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PaceFields = [String: Any]

private func paceRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func paceField<T>(_ input: PaceFields, _ key: String) throws -> T {
    try paceRequire(input[key] as? T)
}

private func paceWait(_ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20)
    while true {
        if ready() { return true }
        if Date() >= deadline { return false }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
}

private func paceChannel(_ id: PeerId, left: Bool, community: PeerId?) -> TelegramChannel {
    TelegramChannel(id: id, accessHash: .personal(77), title: "C", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: left ? .left : .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: community)
}

private func paceCommunity(_ id: PeerId, collapsed: Bool) -> TelegramCommunity {
    TelegramCommunity(id: id, accessHash: .personal(5), title: "Community", photo: [], creationDate: 1,
        participationStatus: .member, flags: [], collapsedInDialogs: collapsed, adminRights: nil, defaultBannedRights: nil)
}

func observeLinkedViewmorePolling(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [PaceFields] = try paceField(input, "steps")
    let replies: [[UInt8]] = input["replies"] as? [[UInt8]] ?? []
    let core: Bool = try paceField(input, "core")
    var result: PaceFields = [:]
    let method = "updates.getChannelDifference"
    try host.withAccount { base, engine in
        engine.enqueue(method, replies.map { .value(Data($0)) })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("viewmore-core-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false,
            useCaches: false, removeDatabaseOnError: true,
            accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        var coreAccount: Account?
        defer {
            coreAccount = nil
            host.drainManager(manager)
        }
        let transaction: (@escaping (Transaction) throws -> Any) throws -> Any = { body in
            let wrapped: Signal<Result<Any, Error>, NoError> = base.postbox.transaction { transaction in
                Result { try body(transaction) }
            }
            return try host.first(wrapped).get()
        }
        _ = try transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: base.peerId,
                state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
            return NSNull()
        }
        if core {
            let account = Account(accountManager: manager, id: AccountRecordId(rawValue: 2), basePath: base.basePath,
                testingEnvironment: true, postbox: base.postbox, network: base.network, networkArguments: base.networkArguments,
                peerId: base.peerId, auxiliaryMethods: base.auxiliaryMethods, supplementary: true, isSupportUser: false,
                syncCoreVariant: .core)
            coreAccount = account
            account.stateManager.reset()
        }
        let tracker = try paceRequire(coreAccount?.viewTracker ?? base.viewTracker)
        var subscriptions: [String: Disposable] = [:]
        defer {
            for subscription in subscriptions.values {
                subscription.dispose()
            }
        }
        let forgotten = Atomic<[Int64]>(value: [])
        tracker.resetPeerHoleManagement = { peerId in
            _ = forgotten.modify { $0 + [peerId.toInt64()] }
        }
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try paceField(step, "op")
            switch operation {
            case "channel":
                let id = PeerId(try paceField(step, "peer") as Int64)
                let community = (step["community"] as? Int64).map { PeerId($0) }
                let collapsed = step["collapsed"] as? Bool ?? false
                let left = step["left"] as? Bool ?? false
                return try transaction { transaction in
                    var peers: [Peer] = [paceChannel(id, left: left, community: community)]
                    if let community {
                        peers.append(paceCommunity(community, collapsed: collapsed))
                    }
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                    return NSNull()
                }
            case "stored":
                let id = PeerId(try paceField(step, "peer") as Int64)
                let pts: Int32 = try paceField(step, "pts")
                return try transaction { transaction in
                    transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
                    transaction.setPeerChatState(id, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                    return NSNull()
                }
            case "poll":
                let name: String = try paceField(step, "name")
                subscriptions[name] = tracker.polledChannel(peerId: PeerId(try paceField(step, "peer") as Int64)).start()
                return NSNull()
            case "await":
                let count: Int = try paceField(step, "count")
                return paceWait { engine.payloads(method).count >= count }
            case "pts":
                let id = PeerId(try paceField(step, "peer") as Int64)
                let expected: Int32 = try paceField(step, "value")
                return paceWait {
                    let stored = try? transaction { transaction in
                        (transaction.getPeerChatState(id) as? ChannelState)?.pts ?? 0
                    }
                    return stored as? Int32 == expected
                }
            case "idle":
                RunLoop.current.run(until: Date().addingTimeInterval(try paceField(step, "seconds")))
                return engine.payloads(method).count
            case "open":
                let name: String = try paceField(step, "name")
                let loaded = Atomic<Bool>(value: false)
                let location = ChatLocationInput.peer(peerId: PeerId(try paceField(step, "peer") as Int64), threadId: nil)
                let signal = tracker.aroundMessageHistoryViewForLocation(location, index: .upperBound, anchorIndex: .upperBound, count: 40,
                    trackHoles: false, fixedCombinedReadStates: nil)
                subscriptions[name] = signal.start(next: { _ in _ = loaded.swap(true) })
                return paceWait { loaded.with { $0 } }
            case "dispose":
                subscriptions.removeValue(forKey: try paceField(step, "name"))?.dispose()
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                return NSNull()
            case "forgotten":
                RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                return forgotten.with { $0 }
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = engine.payloads(method).map { [UInt8]($0) }
        subscriptions.values.forEach { $0.dispose() }
        subscriptions.removeAll()
    }
    return result
}
#endif
