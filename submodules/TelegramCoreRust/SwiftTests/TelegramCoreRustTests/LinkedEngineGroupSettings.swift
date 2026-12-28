#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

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

private func makePeer(_ id: PeerId) -> Peer {
    let raw = id.id._internalGetInt64Value()
    if id.namespace == Namespaces.Peer.CloudUser {
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "U", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "C", username: nil, photo: [], creationDate: 1, version: 0, participationStatus: .member,
        info: .group(TelegramChannelGroupInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func pack(_ id: Int64, shortName: String) -> StickerPackCollectionInfo {
    StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: id), flags: [], accessHash: id + 1,
        title: "P\(id)", shortName: shortName, thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 0, count: 0)
}

private func events<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) throws -> Any {
    let expectation = XCTestExpectation(description: "terminal")
    let result = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        _ = result.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = result.modify { $0 + ["error \(error)"] }
        expectation.fulfill()
    }, completed: {
        _ = result.modify { $0 + ["done"] }
        expectation.fulfill()
    })
    defer { disposable.dispose() }
    guard XCTWaiter.wait(for: [expectation], timeout: 20) == .completed else {
        throw CocoaError(.featureUnsupported)
    }
    return result.with { $0 }
}

private func describeCache(_ data: CachedPeerData?) -> Any {
    if let data = data as? CachedChannelData {
        return ["channel", data.flags.contains(.adsRestricted), data.flags.contains(.preHistoryEnabled), opt(data.stickerPack?.title), opt(data.emojiPack?.title),
            opt(data.slowModeTimeout), opt(data.mainProfileTab?.rawValue)] as [Any]
    }
    if let data = data as? CachedUserData {
        return ["user", data.flags.contains(.adsEnabled), opt(data.mainProfileTab?.rawValue)] as [Any]
    }
    if data is CachedGroupData {
        return ["group"] as [Any]
    }
    return NSNull()
}

private func stickerData(_ value: PeerSpecificStickerPackData) -> Any {
    [opt(value.packInfo.map { [$0.0.title, $0.1.count] as [Any] }), value.canSetup] as [Any]
}

func observeLinkedEngineGroupSettings(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, scripted in
        let engine = TelegramEngine(account: account)
        for (method, values) in input["replies"] as! [String: [[String: Any]]] {
            scripted.enqueue(method, values.map { value in
                if let error = value["error"] as? String {
                    return .rpcError(400, error)
                }
                return .value(Data(value["bytes"] as! [UInt8]))
            })
        }
        var watched: [Any] = []
        let watch = MetaDisposable()
        let seen = Atomic<[Any]>(value: [])
        defer { watch.dispose() }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "peers":
                let peers = (a[1] as! [Any]).map { makePeer(peerId($0)) }
                _ = try host.terminal(account.postbox.transaction { $0.updatePeersInternal(peers, update: { _, updated in updated }) })
            case "cache":
                let id = peerId(a[1])
                let kind = a[2] as! String
                _ = try host.terminal(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [id], update: { _, _ in
                        switch kind {
                        case "channel": return CachedChannelData()
                        case "user": return CachedUserData()
                        default: return CachedGroupData()
                        }
                    })
                })
            case "read":
                let id = peerId(a[1])
                trace.append(try host.first(account.postbox.transaction { describeCache($0.getPeerCachedData(peerId: id)) }))
            case "stickers":
                let info = (a[2] as? String).map { pack(5, shortName: $0) }
                trace.append(try events(engine.peers.updateGroupSpecificStickerset(peerId: peerId(a[1]), info: info)) { _ in "value" })
            case "emoji":
                let info = (a[2] as? String).map { pack(6, shortName: $0) }
                trace.append(try events(engine.peers.updateGroupSpecificEmojiset(peerId: peerId(a[1]), info: info)) { _ in "value" })
            case "restrictAds":
                trace.append(try events(engine.peers.updateChannelRestrictAdMessages(peerId: peerId(a[1]), restricted: a[2] as! Bool)) { _ in "value" })
            case "adsEnabled":
                trace.append(try events(engine.accountData.updateAdMessagesEnabled(enabled: a[1] as! Bool)) { _ in "value" })
            case "history":
                trace.append(try events(engine.peers.updateChannelHistoryAvailabilitySettingsInteractively(peerId: peerId(a[1]), historyAvailableForNewMembers: a[2] as! Bool)) { _ in "value" })
            case "slowMode":
                trace.append(try events(engine.peers.updateChannelSlowModeInteractively(peerId: peerId(a[1]), timeout: (a[2] as? NSNumber)?.int32Value)) { _ in "value" })
            case "mainTab":
                let tab = TelegramProfileTab(rawValue: Int32(int(a[2])))!
                trace.append(try events(engine.peers.setMainProfileTab(peerId: peerId(a[1]), tab: tab)) { _ in "value" })
            case "signatures":
                trace.append(try events(engine.peers.toggleShouldChannelMessagesSignatures(peerId: peerId(a[1]), signaturesEnabled: a[2] as! Bool, profilesEnabled: a[3] as! Bool)) { _ in "value" })
            case "watchPack":
                let id = peerId(a[2])
                let signal = a[1] as! String == "emoji" ? engine.peers.peerSpecificEmojiPack(peerId: id) : engine.peers.peerSpecificStickerPack(peerId: id)
                _ = seen.swap([])
                watch.set(signal.start(next: { value in
                    let row = stickerData(value)
                    _ = seen.modify { $0 + [row] }
                }))
            case "emissions":
                let count = Int(int(a[1]))
                let deadline = Date().addingTimeInterval(20)
                while seen.with({ $0.count }) < count {
                    if Date() > deadline {
                        throw CocoaError(.featureUnsupported)
                    }
                    Thread.sleep(forTimeInterval: 0.01)
                }
                watched = seen.with { $0 }
                trace.append(watched)
            case "flags":
                let id = peerId(a[1])
                let canSet = a[2] as! Bool
                let about = a[3] as! String
                _ = try host.terminal(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [id], update: { _, current in
                        let data = current as? CachedChannelData ?? CachedChannelData()
                        return data.withUpdatedFlags(canSet ? [.canSetStickerSet] : []).withUpdatedAbout(about)
                    })
                })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
