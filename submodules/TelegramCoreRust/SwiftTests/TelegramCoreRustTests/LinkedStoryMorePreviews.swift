#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func peerId(_ value: Any) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value((value as! NSNumber).int64Value))
}

private func media(_ value: Any) -> Media {
    guard let number = value as? NSNumber else {
        return TelegramMediaMap(latitude: 1.0, longitude: 2.0, heading: nil, accuracyRadius: nil, venue: nil)
    }
    let id = number.int64Value
    let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 1, sizeSpec: "x", size: nil, fileReference: Data([1]))
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1, height: 1), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func spin(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20.0)
    while !condition() {
        if Date() >= deadline {
            return false
        }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    return true
}

private func rows(_ state: StoryListContextState) -> [Any] {
    state.items.map { [$0.storyItem.id, optional($0.storyItem.media.id?.id), $0.storyItem.isPending] as [Any] }
}

private func expiringRows(_ state: PeerExpiringStoryListContext.State) -> [Any] {
    state.items.map { item -> [Any] in
        switch item {
        case let .item(item):
            return [item.id, "item"]
        case let .placeholder(id, _, _):
            return [id, "placeholder"]
        }
    }
}

func observeLinkedStoryMorePreviews(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        let engine = TelegramEngine(account: account)
        var contexts: [String: BotPreviewStoryListContext] = [:]
        var states: [String: StoryListContextState] = [:]
        var expiring: PeerExpiringStoryListContext?
        var expiringState: PeerExpiringStoryListContext.State?
        var disposables: [Disposable] = []
        let logged = Atomic<[String]>(value: [])
        let previousTap = Logger.shared.tap
        let previousTags = Logger.shared.tapTags
        defer {
            Logger.shared.tap = previousTap
            Logger.shared.tapTags = previousTags
            for disposable in disposables { disposable.dispose() }
            contexts.removeAll()
            expiring = nil
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        for action in input["actions"] as! [[Any]] {
            let name = action.count > 1 ? action[1] as? String ?? "" : ""
            switch action[0] as! String {
            case "users":
                try host.seedUsers((action[1] as! [NSNumber]).map { $0.int64Value }, in: account)
            case "enqueue":
                network.enqueue(name, (action[2] as! [Any]).map { value in
                    if let error = value as? [Any], error.count == 2, error[1] is String { return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String) }
                    return .value(Data(value as! [UInt8]))
                })
            case "route":
                let reply = Data(action[2] as! [UInt8])
                network.route(name, { _ in .value(reply) })
            case "sent":
                _ = spin { network.payloads(name).count >= action[2] as! Int }
                trace.append(network.payloads(name).map { Array($0) })
            case "payloads":
                trace.append(network.payloads(name).map { Array($0) })
            case "cache":
                let peer = peerId(action[1])
                let items = (action[2] as? [Any])?.map { CachedUserData.BotPreview.Item(media: media($0), timestamp: 10) }
                _ = try transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peer]) { _, data in
                        let current = data as? CachedUserData ?? CachedUserData()
                        return items.map { current.withUpdatedBotPreview(CachedUserData.BotPreview(items: $0, alternativeLanguageCodes: [])) } ?? current
                    }
                }
            case "cached":
                let peer = peerId(action[1])
                trace.append(try transaction { value -> Any in
                    guard let data = value.getPeerCachedData(peerId: peer) as? CachedUserData else { return NSNull() }
                    return [optional(data.botPreview?.items.map { optional($0.media.id?.id) })] as [Any]
                })
            case "pending":
                let items = (action[1] as! [[Any]]).map { row in
                    Stories.PendingItem(target: .botPreview(id: peerId(row[0]), language: row[1] as? String), stableId: (row[2] as! NSNumber).int32Value, timestamp: 100, media: media(row[3]), mediaAreas: [], text: "", entities: [], embeddedStickers: [], pin: false, privacy: EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: []), isForwardingDisabled: false, period: 86400, randomId: 1, forwardInfo: nil, folders: [], music: nil, uploadInfo: nil)
                }
                _ = try transaction { $0.setLocalStoryState(state: CodableEntry(Stories.LocalState(items: items))) }
            case "context":
                let context = BotPreviewStoryListContext(account: account, engine: engine, peerId: peerId(action[2]), language: action[3] as? String, assumeEmpty: false)
                contexts[name] = context
                disposables.append((context.state |> deliverOnMainQueue).start(next: { states[name] = $0 }))
            case "items":
                let count = action[2] as! Int
                _ = spin { states[name].map { !$0.isLoading && $0.items.count == count } ?? false }
                trace.append(optional(states[name].map { rows($0) }))
            case "reorder":
                contexts[name]!.reorderItems(media: (action[2] as! [Any]).map(media))
            case "tap":
                let peer = peerId(action[1])
                Logger.shared.tapTags = ["SynchronizePeerStories"]
                Logger.shared.tap = { _, line in
                    _ = logged.modify { $0 + [line.replacingOccurrences(of: "\(peer)", with: "\(peer.id._internalGetInt64Value())")] }
                }
            case "logged":
                trace.append(logged.with { $0 })
            case "poll":
                let finished = Atomic<Bool>(value: false)
                disposables.append(_internal_pollPeerStories(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: peerId(action[1]), retryingTransientErrors: action[2] as! Bool).start(completed: { _ = finished.swap(true) }))
                trace.append(spin { finished.with { $0 } })
            case "expiring":
                let context = PeerExpiringStoryListContext(account: account, peerId: peerId(action[1]))
                expiring = context
                disposables.append((context.state |> deliverOnMainQueue).start(next: { expiringState = $0 }))
            case "expiringItems":
                let count = action[1] as! Int
                _ = spin { expiringState.map { !$0.isLoading && $0.items.count == count } ?? false }
                trace.append(optional(expiringState.map { expiringRows($0) }))
            default:
                throw NSError(domain: "story_more_previews", code: 1, userInfo: [NSLocalizedDescriptionKey: "unknown action \(action[0])"])
            }
        }
        withExtendedLifetime(expiring) {}
    }
    return trace
}
#endif
