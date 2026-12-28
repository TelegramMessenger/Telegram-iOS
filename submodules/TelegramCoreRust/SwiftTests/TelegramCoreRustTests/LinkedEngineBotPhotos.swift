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

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func makePeer(_ fields: Fields) throws -> Peer {
    let id = peerId(fields["id"]!)
    let name = fields["name"] as? String ?? ""
    let hash = fields["hash"].map { TelegramPeerAccessHash.personal(int($0)) }
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        let bot = fields["bot"] as? Bool ?? false
        return TelegramUser(id: id, accessHash: hash, firstName: name, lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 3, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 4)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func photo(_ value: TelegramPeerPhoto) -> Any {
    var reference: Any = NSNull()
    if let cloud = value.reference, case let .cloud(imageId, accessHash, fileReference) = cloud {
        reference = [imageId, accessHash, opt(fileReference.map { $0.map { Int($0) } })] as [Any]
    }
    let representations = value.image.representations.map { item -> Any in
        [item.dimensions.width, item.dimensions.height, item.resource.id.stringRepresentation] as [Any]
    }
    return [
        "id": value.image.imageId.id,
        "date": value.date,
        "index": value.index,
        "total": value.totalCount,
        "message": opt(value.messageId.map { [key($0.peerId), $0.namespace, $0.id] as [Any] }),
        "reference": reference,
        "sizes": representations,
    ] as Fields
}

private func events<T>(_ signal: Signal<T, NoError>, _ value: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let values = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = values.modify { $0 + [value(next)] }
    }, completed: {
        _ = values.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: 5) != .completed {
        _ = values.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return values.with { $0 }
}

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    let peers = engine.peers
    switch a[0] as! String {
    case "seed":
        let records = try (a[1] as! [Fields]).map(makePeer)
        return try host.terminal(account.postbox.transaction { updatePeersCustom(transaction: $0, peers: records, update: { _, updated in updated }) })
    case "photos":
        return events(peers.requestPeerPhotos(peerId: peerId(a[1]))) { $0.map(photo) }
    case "request":
        let signal = peers.requestRecommendedBots(peerId: peerId(a[1]), forceUpdate: a[2] as! Bool)
        return events(signal) { _ in "value" }
    case "bots":
        return try host.first(peers.recommendedBots(peerId: peerId(a[1])) |> map { result -> Any in
            opt(result.map { [$0.bots.map { [key($0.id), $0.debugDisplayTitle] as [Any] }, $0.count] as [Any] })
        })
    case "botIds":
        return try host.first(_internal_recommendedBotPeerIds(account: account, peerId: peerId(a[1])) |> map { result -> Any in
            opt(result.map { $0.map(key) })
        })
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEngineBotPhotos(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, scripted in
        for (method, replies) in input["replies"] as! [String: [Fields]] {
            for reply in replies {
                if let error = reply["error"] as? String {
                    scripted.enqueue(method, [.error(error)])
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
