#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias Fields = [String: Any]

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func optionalPeerId(_ value: Any) -> PeerId? {
    value is NSNull ? nil : peerId(value)
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func outcome<T, E>(_ signal: Signal<T, E>, _ value: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error).replacingOccurrences(of: "TelegramCore.", with: "")] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: 9) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func makePeer(_ fields: Fields) throws -> Peer {
    let id = peerId(fields["id"]!)
    let name = fields["name"] as? String ?? ""
    let hash = fields["hash"].map { TelegramPeerAccessHash.personal(int($0)) }
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return TelegramUser(id: id, accessHash: hash, firstName: name, lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 3, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 4)
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: hash, title: name, username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private let displayAsEntry = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGroupCallDisplayAsPeers, key: ValueBoxKey("k"))

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    let peers = engine.peers
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        try host.terminal(account.postbox.transaction(body))
    }
    func read(_ body: @escaping (Transaction) -> Any) throws -> Any {
        try host.first(account.postbox.transaction(body))
    }
    switch a[0] as! String {
    case "seed":
        let records = try (a[1] as! [Fields]).map(makePeer)
        return try write { updatePeersCustom(transaction: $0, peers: records, update: { _, updated in updated }) }
    case "createGroup":
        let ttl = (a[3] as? NSNumber)?.int32Value
        return outcome(peers.createGroup(title: a[1] as! String, peerIds: (a[2] as! [Any]).map(peerId), ttlPeriod: ttl)) { result -> Any in
            opt(result.map { created -> Any in
                let forbidden = created.result.forbiddenPeers.map {
                    [key($0.peer.id), $0.canInviteWithPremium, $0.premiumRequiredToContact] as [Any]
                }
                return [key(created.peerId), forbidden] as [Any]
            })
        }
    case "createChannel":
        return outcome(peers.createChannel(title: a[1] as! String, description: a[2] as? String)) { key($0) }
    case "createSupergroup":
        let signal = peers.createSupergroup(title: a[1] as! String, description: a[2] as? String, isForum: a[3] as! Bool,
            isForHistoryImport: a[4] as! Bool, ttlPeriod: (a[5] as? NSNumber)?.int32Value)
        return outcome(signal) { key($0) }
    case "delete":
        return outcome(peers.deleteChannel(peerId: peerId(a[1]))) { "value" }
    case "convert":
        let processed = Atomic<[Any]>(value: [])
        let signal = peers.convertGroupToSupergroup(peerId: peerId(a[1]), additionalProcessing: { id in
            _ = processed.modify { $0 + [key(id)] }
            return .complete()
        })
        let events = outcome(signal) { key($0) }
        return [events, processed.with { $0 }] as [Any]
    case "gigagroup":
        return outcome(convertGroupToGigagroup(account: account, peerId: peerId(a[1]))) { _ in "value" }
    case "groups":
        return outcome(peers.availableGroupsForChannelDiscussion()) { $0.map { [key($0.id), $0.debugDisplayTitle] as [Any] } }
    case "stored":
        let id = peerId(a[1])
        return try read { opt($0.getPeer(id).map { EnginePeer($0).debugDisplayTitle }) }
    case "discussion":
        return outcome(peers.updateGroupDiscussionForChannel(channelId: optionalPeerId(a[1]), groupId: optionalPeerId(a[2]))) { $0 }
    case "link":
        let id = peerId(a[1])
        let other = optionalPeerId(a[2])
        return try write { $0.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in CachedChannelData().withUpdatedLinkedDiscussionPeerId(.known(other)) }) }
    case "linked":
        let id = peerId(a[1])
        return try read { transaction in
            guard let data = transaction.getPeerCachedData(peerId: id) as? CachedChannelData else {
                return NSNull()
            }
            switch data.linkedDiscussionPeerId {
            case .unknown:
                return "unknown"
            case let .known(value):
                return ["known", opt(value.map(key))] as [Any]
            }
        }
    case "putDisplayAs":
        return try write { $0.putItemCacheEntry(id: displayAsEntry, entry: CodableEntry(data: Data())) }
    case "displayAs":
        return try read { $0.retrieveItemCacheEntry(id: displayAsEntry) != nil }
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEngineGroupLifecycle(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, scripted in
        for (method, replies) in input["replies"] as! [String: [Fields]] {
            for reply in replies {
                if let error = reply["error"] as? String {
                    let code = (reply["code"] as? NSNumber)?.int32Value ?? 400
                    scripted.enqueue(method, [.rpcError(code, error)])
                } else {
                    scripted.enqueue(method, [.value(Data((reply["bytes"] as! [NSNumber]).map { $0.uint8Value }))])
                }
            }
        }
        let engine = TelegramEngine(account: account)
        let trace = try (input["actions"] as! [[Any]]).map { try apply($0, account: account, engine: engine, host: host) }
        var requests: Fields = [:]
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map { $0.map { Int($0) } }
        }
        output = ["trace": trace, "requests": requests]
    }
    return output
}
#endif
