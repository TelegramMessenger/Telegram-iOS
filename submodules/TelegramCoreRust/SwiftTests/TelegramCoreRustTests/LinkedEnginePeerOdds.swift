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
    if XCTWaiter.wait(for: [ended], timeout: 5) != .completed {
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

private func pack(_ id: Int64) -> StickerPackCollectionInfo {
    StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: id), flags: [], accessHash: id + 500,
        title: "p\(id)", shortName: "p\(id)", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 1, count: 0)
}

private func botInfo(_ commands: [Any]) -> BotInfo {
    let commands = commands.map { BotCommand(text: $0 as! String, description: "d-\($0 as! String)") }
    return BotInfo(description: "", photo: nil, video: nil, commands: commands, menuButton: .commands, privacyPolicyUrl: nil,
        appSettings: nil, verifierSettings: nil)
}

private func terms(_ value: TermsOfServiceUpdate?) -> Any {
    opt(value.map { [$0.id, $0.text, $0.entities.map { [$0.range.lowerBound, $0.range.upperBound] }, opt($0.ageConfirmation)] as [Any] })
}

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    let peers = engine.peers
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        try host.terminal(account.postbox.transaction(body))
    }
    func read(_ body: @escaping (Transaction) -> Any) throws -> Any {
        try host.first(account.postbox.transaction(body))
    }
    func cache(_ id: PeerId, _ data: CachedPeerData) throws -> Any {
        try write { $0.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in data }) }
    }
    switch a[0] as! String {
    case "seed":
        let records = try (a[1] as! [Fields]).map(makePeer)
        return try write { updatePeersCustom(transaction: $0, peers: records, update: { _, updated in updated }) }
    case "cacheUser":
        let flags: CachedUserFlags = (a[2] as! Bool) ? [.myCopyProtectionEnabled] : []
        return try cache(peerId(a[1]), CachedUserData().withUpdatedFlags(flags).withUpdatedMyCopyProtectionEnableDate((a[2] as! Bool) ? 5 : nil))
    case "protect":
        let id = peerId(a[1])
        let request = (a[3] as? NSNumber).map { MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: $0.int32Value) }
        return outcome(peers.toggleMessageCopyProtection(peerId: id, enabled: a[2] as! Bool, requestMessageId: request)) { String(describing: $0) }
    case "protection":
        let id = peerId(a[1])
        return try read { transaction in
            guard let data = transaction.getPeerCachedData(peerId: id) as? CachedUserData else {
                return NSNull()
            }
            let date: Any = opt(data.myCopyProtectionEnableDate.map { abs(Int64($0) - Int64(Date().timeIntervalSince1970)) < 120 ? "now" as Any : $0 as Any })
            return [data.flags.contains(.myCopyProtectionEnabled), date] as [Any]
        }
    case "assign":
        let signal = peers.assignCollectibleUsername(username: a[1] as! String, to: optionalPeerId(a[2]), previousPeerId: optionalPeerId(a[3]))
        return outcome(signal) { result -> Any in
            switch result {
            case .assigned:
                return "assigned"
            case let .wallet(address, payload, amount):
                return ["wallet", address, payload.map { Int($0) }, amount] as [Any]
            }
        }
    case "commandsUser":
        let info: BotInfo? = (a[2] as? [Any]).map(botInfo)
        return try cache(peerId(a[1]), CachedUserData().withUpdatedBotInfo(info))
    case "commandsGroup", "commandsChannel":
        let infos = (a[2] as! [[Any]]).map { CachedPeerBotInfo(peerId: peerId($0[0]), botInfo: botInfo($0[1] as! [Any])) }
        let data: CachedPeerData = a[0] as! String == "commandsGroup" ? CachedGroupData().withUpdatedBotInfos(infos) : CachedChannelData().withUpdatedBotInfos(infos)
        return try cache(peerId(a[1]), data)
    case "commands":
        return try host.first(peers.peerCommands(id: peerId(a[1])) |> map { result -> Any in
            result.commands.map { [key($0.peer.id), $0.command.text, $0.command.description] as [Any] }
        })
    case "exceptions":
        return outcome(peers.notificationExceptionsList()) { list -> Any in
            let names = list.peers.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) }
            let settings = list.settings.sorted { key($0.key).lexicographicallyPrecedes(key($1.key)) }.map { id, value -> Any in
                [key(id), String(describing: value.muteState)] as [Any]
            }
            return [names, settings] as [Any]
        }
    case "cachePack":
        let data = CachedChannelData()
            .withUpdatedFlags((a[2] as! Bool) ? [.canSetStickerSet] : [])
            .withUpdatedStickerPack((a[3] as? NSNumber).map { pack($0.int64Value) })
            .withUpdatedEmojiPack((a[4] as? NSNumber).map { pack($0.int64Value) })
        return try cache(peerId(a[1]), data)
    case "stickerPack", "emojiPack":
        let id = peerId(a[1])
        let signal = a[0] as! String == "emojiPack" ? peers.peerSpecificEmojiPack(peerId: id) : peers.peerSpecificStickerPack(peerId: id)
        return outcome(signal |> take(Int(int(a[2])))) { result -> Any in
            let info: Any = opt(result.packInfo.map { value -> Any in
                let info = value.0._parse()
                return [info.id.id, info.title, value.1.count] as [Any]
            })
            return [info, result.canSetup] as [Any]
        }
    case "syncTerms":
        let applied = Atomic<[Any]>(value: [])
        let result = try host.first(synchronizeTermsOfServiceOnce(network: account.network, apply: { update in
            _ = applied.modify { $0 + [terms(update)] }
        }))
        return [String(describing: result), applied.with { $0 }] as [Any]
    case "pollTerms":
        let disposable = managedTermsOfServiceUpdates(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
        let result = try host.first(account.stateManager.termsOfServiceUpdate |> filter { $0 != nil } |> map { terms($0) })
        disposable.dispose()
        return result
    case "acceptTerms":
        let events = outcome(engine.accountData.acceptTermsOfService(id: a[1] as! String)) { _ in "value" }
        let current = try host.first(account.stateManager.termsOfServiceUpdate |> map { terms($0) })
        return [events, current] as [Any]
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEnginePeerOdds(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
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
