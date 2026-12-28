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

private func userId(_ value: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(value))
}

private func packId(_ namespace: Int32, _ id: Int64) -> ItemCollectionId {
    ItemCollectionId(namespace: namespace, id: id)
}

private func pack(_ namespace: Int32, _ id: Int64, _ title: String) -> StickerPackCollectionInfo {
    StickerPackCollectionInfo(id: packId(namespace, id), flags: [], accessHash: id + 500, title: title, shortName: title, thumbnail: nil,
        thumbnailFileId: nil, immediateThumbnailData: nil, hash: 1, count: 0)
}

private func itemId(_ value: Int64) -> MemoryBuffer {
    var value = value
    return MemoryBuffer(data: withUnsafeBytes(of: &value) { Data($0) })
}

private func featured(_ value: FeaturedStickerPackItem) -> Any {
    let info = value.info._parse()
    return [info.id.id, info.title, value.unread] as [Any]
}

private func value<T>(_ signal: Signal<T, NoError>, host: OfflineAccountCase, _ describe: (T) -> Any) throws -> Any {
    describe(try host.first(signal))
}

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    typealias Item = TelegramEngine.EngineData.Item
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        try host.terminal(account.postbox.transaction(body))
    }
    switch a[0] as! String {
    case "featured":
        let collection = a[1] as! String == "emoji" ? Namespaces.OrderedItemList.CloudFeaturedEmojiPacks : Namespaces.OrderedItemList.CloudFeaturedStickerPacks
        let records = (a[2] as! [[Any]]).map { item -> OrderedItemListEntry in
            let id = int(item[0])
            guard let title = item[1] as? String else {
                return OrderedItemListEntry(id: itemId(id), contents: CodableEntry(data: Data()))
            }
            let info = StickerPackCollectionInfo.Accessor(pack(Namespaces.ItemCollection.CloudStickerPacks, id, title))
            let entry = FeaturedStickerPackItem(info: info, topItems: [], unread: item[2] as! Bool)
            return OrderedItemListEntry(id: itemId(id), contents: CodableEntry(entry)!)
        }
        return try write { $0.replaceOrderedItemListItems(collectionId: collection, items: records) }
    case "reviews":
        let records = (a[1] as! [[Any]]).map { item -> OrderedItemListEntry in
            let id = int(item[0])
            if item.count == 1 {
                return OrderedItemListEntry(id: itemId(id), contents: CodableEntry(data: Data()))
            }
            let review = NewBotConnectionReview(botId: userId(id), device: item[1] as? String, location: item[2] as? String,
                timestamp: (item[3] as? NSNumber)?.int32Value)
            return OrderedItemListEntry(id: itemId(id), contents: CodableEntry(review)!)
        }
        return try write { $0.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.NewBotConnectionReviews, items: records) }
    case "packs":
        let namespace = Int32(int(a[1]))
        let records = (a[2] as! [[Any]]).map { item -> (ItemCollectionId, ItemCollectionInfo) in
            (packId(namespace, int(item[0])), pack(namespace, int(item[0]), item[1] as! String))
        }
        return try write { $0.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: records) }
    case "contacts":
        let users = (a[1] as! [[Any]]).map { item -> Peer in
            let id = int(item[0])
            var flags: UserInfoFlags = []
            if item[1] as! Bool {
                flags.insert(.isCloseFriend)
            }
            return TelegramUser(id: userId(id), accessHash: .personal(id), firstName: "u\(id)", lastName: nil, username: nil, phone: nil,
                photo: [], botInfo: nil, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil,
                nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil,
                verificationIconFileId: nil)
        }
        return try write { transaction in
            updatePeersCustom(transaction: transaction, peers: users, update: { _, updated in updated })
            transaction.replaceContactPeerIds(Set(users.map(\.id)))
            if let first = users.first {
                transaction.updatePeerPresencesInternal(presences: [first.id: TelegramUserPresence(status: .present(until: 9), lastActivity: 1)], merge: { _, updated in updated })
            }
        }
    case "recent":
        let enabled = a[1] as! Bool
        let ids = (a[2] as! [NSNumber]).map { userId($0.int64Value) }
        return try write { $0.putItemCacheEntry(id: cachedRecentPeersEntryId(), entry: CodableEntry(CachedRecentPeers(enabled: enabled, ids: ids))!) }
    case "stickers", "emoji":
        let describe: ([FeaturedStickerPackItem]) -> Any = { $0.map(featured) }
        if a[0] as! String == "emoji" {
            return try value(engine.data.get(Item.Collections.FeaturedEmojiPacks()), host: host, describe)
        }
        return try value(engine.data.get(Item.Collections.FeaturedStickerPacks()), host: host, describe)
    case "readReviews":
        return try value(engine.data.get(Item.OrderedLists.NewBotConnectionReviews()), host: host) {
            $0.map { [$0.botId.id._internalGetInt64Value(), opt($0.device), opt($0.location), opt($0.timestamp)] as [Any] }
        }
    case "readList":
        let name = a[1] as! String
        let collection = name == "emoji" ? Namespaces.OrderedItemList.CloudFeaturedEmojiPacks : Namespaces.OrderedItemList.NewBotConnectionReviews
        return try value(engine.data.get(Item.OrderedLists.ListItems(collectionId: collection)), host: host) {
            $0.map { $0.id.makeData().map { Int($0) } }
        }
    case "packInfos":
        return try value(engine.data.get(Item.ItemCollections.InstalledPackInfos(namespace: Int32(int(a[1])))), host: host) {
            $0.map { [$0.id.id, ($0.info as! StickerPackCollectionInfo).title] as [Any] }
        }
    case "packIds":
        return try value(engine.data.get(Item.ItemCollections.InstalledPackIds(namespace: Int32(int(a[1])))), host: host) {
            $0.sorted { $0.id < $1.id }.map { [$0.namespace, $0.id] as [Any] }
        }
    case "list":
        return try value(engine.data.get(Item.Contacts.List(includePresences: a[1] as! Bool)), host: host) { list in
            let ids = list.peers.map { $0.id.id._internalGetInt64Value() }.sorted()
            let presences = list.presences.keys.map { $0.id._internalGetInt64Value() }.sorted()
            return [ids, presences] as [Any]
        }
    case "top":
        return try value(engine.data.get(Item.Contacts.Top()), host: host) { $0.map { $0.id._internalGetInt64Value() } }
    case "closeFriends":
        return try value(engine.data.get(Item.Contacts.CloseFriends()), host: host) { $0.map { $0.id.id._internalGetInt64Value() }.sorted() }
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEngineDataLists(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, _ in
        let engine = TelegramEngine(account: account)
        output = try (input["actions"] as! [[Any]]).map { try apply($0, account: account, engine: engine, host: host) }
    }
    return output
}
#endif
