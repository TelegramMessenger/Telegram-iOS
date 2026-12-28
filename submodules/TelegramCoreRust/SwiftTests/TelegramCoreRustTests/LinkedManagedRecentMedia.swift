#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func recentNumber(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func recentCollection(_ name: String) throws -> Int32 {
    switch name {
    case "recentStickers": return Namespaces.OrderedItemList.CloudRecentStickers
    case "recentGifs": return Namespaces.OrderedItemList.CloudRecentGifs
    case "savedStickers": return Namespaces.OrderedItemList.CloudSavedStickers
    case "greetingStickers": return Namespaces.OrderedItemList.CloudGreetingStickers
    case "premiumStickers": return Namespaces.OrderedItemList.CloudPremiumStickers
    case "allPremiumStickers": return Namespaces.OrderedItemList.CloudAllPremiumStickers
    case "recentStatusEmoji": return Namespaces.OrderedItemList.CloudRecentStatusEmoji
    case "featuredStatusEmoji": return Namespaces.OrderedItemList.CloudFeaturedStatusEmoji
    case "featuredChannelStatusEmoji": return Namespaces.OrderedItemList.CloudFeaturedChannelStatusEmoji
    case "uniqueStarGifts": return Namespaces.OrderedItemList.CloudUniqueStarGifts
    case "profilePhotoEmoji": return Namespaces.OrderedItemList.CloudFeaturedProfilePhotoEmoji
    case "groupPhotoEmoji": return Namespaces.OrderedItemList.CloudFeaturedGroupPhotoEmoji
    case "backgroundIconEmoji": return Namespaces.OrderedItemList.CloudFeaturedBackgroundIconEmoji
    case "disabledChannelStatusEmoji": return Namespaces.OrderedItemList.CloudDisabledChannelStatusEmoji
    case "recentReactions": return Namespaces.OrderedItemList.CloudRecentReactions
    case "topReactions": return Namespaces.OrderedItemList.CloudTopReactions
    case "defaultTagReactions": return Namespaces.OrderedItemList.CloudDefaultTagReactions
    default: throw CocoaError(.featureUnsupported)
    }
}

private func recentList(_ name: String) throws -> RefreshOrderedList {
    switch name {
    case "greetingStickers": return .greetingStickers
    case "premiumStickers": return .premiumStickers
    case "allPremiumStickers": return .allPremiumStickers
    case "recentStatusEmoji": return .recentStatusEmoji
    case "featuredStatusEmoji": return .featuredStatusEmoji
    case "featuredChannelStatusEmoji": return .featuredChannelStatusEmoji
    case "uniqueStarGifts": return .uniqueStarGifts
    case "profilePhotoEmoji": return .profilePhotoEmoji
    case "groupPhotoEmoji": return .groupPhotoEmoji
    case "backgroundIconEmoji": return .backgroundIconEmoji
    case "disabledChannelStatusEmoji": return .disabledChannelStatusEmoji
    case "recentReactions": return .recentReactions
    case "topReactions": return .topReactions
    case "defaultTagReactions": return .defaultTagReactions
    default: throw CocoaError(.featureUnsupported)
    }
}

private func recentLoop(_ name: String, account: Account, forceFetch: Bool) throws -> Signal<Void, NoError> {
    let postbox = account.postbox
    let network = account.network
    switch name {
    case "recentStickers": return managedRecentStickers(postbox: postbox, network: network, forceFetch: forceFetch)
    case "recentGifs": return managedRecentGifs(postbox: postbox, network: network, forceFetch: forceFetch)
    case "savedStickers": return managedSavedStickers(postbox: postbox, network: network, forceFetch: forceFetch)
    case "greetingStickers": return managedGreetingStickers(postbox: postbox, network: network)
    case "premiumStickers": return managedPremiumStickers(postbox: postbox, network: network)
    case "allPremiumStickers": return managedAllPremiumStickers(postbox: postbox, network: network)
    case "recentStatusEmoji": return managedRecentStatusEmoji(postbox: postbox, network: network)
    case "featuredStatusEmoji": return managedFeaturedStatusEmoji(postbox: postbox, network: network)
    case "featuredChannelStatusEmoji": return managedFeaturedChannelStatusEmoji(postbox: postbox, network: network)
    case "uniqueStarGifts": return managedUniqueStarGifts(accountPeerId: account.peerId, postbox: postbox, network: network)
    case "profilePhotoEmoji": return managedProfilePhotoEmoji(postbox: postbox, network: network)
    case "groupPhotoEmoji": return managedGroupPhotoEmoji(postbox: postbox, network: network)
    case "backgroundIconEmoji": return managedBackgroundIconEmoji(postbox: postbox, network: network)
    case "disabledChannelStatusEmoji": return managedDisabledChannelStatusIconEmoji(postbox: postbox, network: network)
    case "recentReactions": return managedRecentReactions(postbox: postbox, network: network)
    case "topReactions": return managedTopReactions(postbox: postbox, network: network)
    case "defaultTagReactions": return managedDefaultTagReactions(postbox: postbox, network: network)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func recentFile(_ id: Int64) -> TelegramMediaFile {
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "seeded", size: nil, attributes: [], alternativeRepresentations: [])
}

private func recentSeed(_ spec: [Any]) throws -> OrderedItemListEntry {
    switch spec[0] as! String {
    case "media":
        let id = recentNumber(spec[1])
        return OrderedItemListEntry(id: RecentMediaItemId(MediaId(namespace: Namespaces.Media.CloudFile, id: id)).rawValue, contents: CodableEntry(RecentMediaItem(recentFile(id)))!)
    case "builtin":
        let item = RecentReactionItem(.builtin(spec[1] as! String))
        return OrderedItemListEntry(id: item.id.rawValue, contents: CodableEntry(item)!)
    case "custom":
        let item = RecentReactionItem(.custom(TelegramMediaFile.Accessor(recentFile(recentNumber(spec[1])))))
        return OrderedItemListEntry(id: item.id.rawValue, contents: CodableEntry(item)!)
    case "stars":
        let item = RecentReactionItem(.stars)
        return OrderedItemListEntry(id: item.id.rawValue, contents: CodableEntry(item)!)
    case "gift":
        let id = recentNumber(spec[1])
        return OrderedItemListEntry(id: RecentStarGiftItemId(id).rawValue, contents: CodableEntry(RecentMediaItem(recentFile(id)))!)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func recentDescribe(_ name: String, _ entry: OrderedItemListEntry) -> Any {
    if name == "savedStickers", let item = entry.contents.get(SavedStickerItem.self) {
        let file = item.file._parse()
        return [RecentMediaItemId(entry.id).mediaId.id, file.fileId.id, file.mimeType, item.stringRepresentations] as [Any]
    }
    if name.hasSuffix("Reactions"), let item = entry.contents.get(RecentReactionItem.self) {
        switch item.content {
        case let .builtin(value): return ["builtin", value] as [Any]
        case let .custom(file): return ["custom", file.fileId.id] as [Any]
        case .stars: return ["stars"] as [Any]
        }
    }
    if name == "uniqueStarGifts" {
        let id = RecentStarGiftItemId(entry.id).id
        if let item = entry.contents.get(RecentStarGiftItem.self) {
            let gift = item.starGift
            var attributes: [[Any]] = []
            for attribute in gift.attributes {
                switch attribute {
                case let .model(_, file, _, crafted): attributes.append(["model", file.fileId.id, crafted])
                case let .pattern(_, file, _): attributes.append(["pattern", file.fileId.id])
                case let .backdrop(_, _, inner, outer, pattern, text, _): attributes.append(["backdrop", inner, outer, pattern, text])
                default: attributes.append(["other"])
                }
            }
            let owner: Int64
            if case let .peerId(peerId) = gift.owner { owner = peerId.toInt64() } else { owner = -1 }
            return [id, gift.id, gift.giftId, gift.title, gift.number, gift.slug, owner, attributes] as [Any]
        }
        return [id, "seeded"] as [Any]
    }
    if let item = entry.contents.get(RecentMediaItem.self) {
        let file = item.media._parse()
        return [RecentMediaItemId(entry.id).mediaId.id, file.fileId.id, file.mimeType] as [Any]
    }
    return ["undecodable"] as [Any]
}

func observeLinkedManagedRecentMedia(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func items(_ name: String) throws -> Any {
            let collection = try recentCollection(name)
            return try host.first(account.postbox.transaction { transaction -> [Any] in
                transaction.getOrderedListItems(collectionId: collection).map { recentDescribe(name, $0) }
            })
        }
        func await_(_ method: String, _ count: Int) throws {
            let deadline = Date().addingTimeInterval(5)
            while engine.payloads(method).count < count {
                if Date() > deadline { throw CocoaError(.fileReadUnknown) }
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        for action in input["actions"] as! [[Any]] {
            let name = action[1] as! String
            switch action[0] as! String {
            case "seed":
                let entries = try (action[2] as! [[Any]]).map(recentSeed)
                let collection = try recentCollection(name)
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    transaction.replaceOrderedItemListItems(collectionId: collection, items: entries)
                    return true
                })
            case "once":
                let outcome = try host.first(synchronizeOrderedListOnce(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, list: try recentList(name), sendsHash: action[2] as! Bool))
                let text: String
                switch outcome {
                case let .answered(next): text = next.map { "answered \($0)" } ?? "answered"
                case .refused: text = "refused"
                case .failed: text = "failed"
                }
                trace.append([text, try items(name)] as [Any])
            case "loop":
                let stored = host.expectation(description: "stored")
                stored.assertForOverFulfill = false
                let waits = action[3] as! [String: Int]
                let expectsValue = action[4] as! Bool
                let disposable = try recentLoop(name, account: account, forceFetch: action[2] as! Bool).start(next: { _ in stored.fulfill() })
                if expectsValue {
                    host.wait(for: [stored], timeout: 5)
                } else {
                    stored.fulfill()
                    host.wait(for: [stored], timeout: 1)
                }
                for (method, count) in waits {
                    try await_(method, count)
                }
                if !expectsValue {
                    Thread.sleep(forTimeInterval: 0.3)
                }
                disposable.dispose()
                trace.append(try items(name))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
