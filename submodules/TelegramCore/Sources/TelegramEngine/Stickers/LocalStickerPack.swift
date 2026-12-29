import Foundation
import MurMurHash32
import Postbox

private struct LocalStickerPackHeader: Decodable {
    let hash: Int32

    init(from decoder: Decoder) throws {
        self.hash = try decoder.container(keyedBy: StringCodingKey.self).decode(Int32.self, forKey: "h")
    }
}

private struct LocalStickerPackContents: Decodable {
    let items: [AdaptedPostboxDecoder.RawObjectData]
    let hash: Int32
    let hasInfo: Bool

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.hasInfo = try container.contains("ind") || (container.contains("in") && !container.decodeNil(forKey: "in"))
        self.items = try container.decode([AdaptedPostboxDecoder.RawObjectData].self, forKey: "it")
        self.hash = try container.decode(Int32.self, forKey: "h")
    }
}

private func localStickerPack<T>(transaction: Transaction, reference: StickerPackReference, installed: (StickerPackCollectionInfo) -> T?, cached: (CodableEntry) -> T?) -> T? {
    func readCache(_ key: ValueBoxKey) -> T? {
        let entryId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedStickerPacks, key: key)
        return transaction.retrieveItemCacheEntry(id: entryId).flatMap(cached)
    }

    func read(_ id: ItemCollectionId) -> T? {
        if let info = transaction.getItemCollectionInfo(collectionId: id) as? StickerPackCollectionInfo, let result = installed(info) {
            return result
        }
        return readCache(CachedStickerPack.cacheKey(id))
    }

    let namespaces = [Namespaces.ItemCollection.CloudStickerPacks, Namespaces.ItemCollection.CloudMaskPacks, Namespaces.ItemCollection.CloudEmojiPacks]
    switch reference {
    case let .id(id, _):
        for namespace in namespaces {
            if let result = read(ItemCollectionId(namespace: namespace, id: id)) { return result }
        }
        return nil
    case let .name(name):
        let name = name.lowercased()
        for namespace in namespaces {
            for (_, value) in transaction.getItemCollectionsInfos(namespace: namespace) {
                if let info = value as? StickerPackCollectionInfo, info.shortName.lowercased() == name, let result = installed(info) {
                    return result
                }
            }
        }
        return readCache(CachedStickerPack.cacheKey(shortName: name))
    case let .dice(emoji):
        return read(ItemCollectionId(namespace: Namespaces.ItemCollection.CloudDice, id: Int64(murMurHashString32(emoji))))
    case .premiumGifts:
        return read(ItemCollectionId(namespace: Namespaces.ItemCollection.CloudPremiumGifts, id: 0))
    case .tonGifts:
        return read(ItemCollectionId(namespace: Namespaces.ItemCollection.CloudTonGifts, id: 0))
    default:
        guard let set = RefreshStickerSet.allCases.first(where: { $0.reference == reference }) else { return nil }
        return read(set.cacheCollectionId)
    }
}

func localStickerHash(transaction: Transaction, reference: StickerPackReference) -> Int32? {
    return localStickerPack(transaction: transaction, reference: reference, installed: { $0.hash }, cached: { $0.get(LocalStickerPackHeader.self)?.hash })
}

func localStickerKey(_ value: String) -> String {
    return value.replacingOccurrences(of: "\u{fe0f}", with: "", options: .literal)
}

func localStickerSlice(transaction: Transaction, reference: StickerPackReference, keys: Set<String>) -> (keys: Set<String>, hash: Int32, items: [String: StickerPackItem])? {
    return localStickerPack(transaction: transaction, reference: reference, installed: { info in
        let items = transaction.getItemCollectionItems(collectionId: info.id).compactMap { $0 as? StickerPackItem }
        guard !items.isEmpty else { return nil }
        var available = Set<String>()
        var found: [String: StickerPackItem] = [:]
        for item in items {
            guard let value = item.getStringRepresentationsOfIndexKeys().first else { continue }
            let key = localStickerKey(value)
            available.insert(key)
            if keys.contains(key) { found[key] = item }
        }
        return (available, info.hash, found)
    }, cached: { entry in
        localCachedStickerSlice(entry: entry, keys: keys)
    })
}

func localCachedStickerSlice(entry: CodableEntry, keys: Set<String>) -> (keys: Set<String>, hash: Int32, items: [String: StickerPackItem])? {
    guard let pack = entry.get(LocalStickerPackContents.self), pack.hasInfo else { return nil }
    var available = Set<String>(minimumCapacity: pack.items.count)
    var found: [String: StickerPackItem] = [:]
    for raw in pack.items where !raw.data.isEmpty {
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: raw.data))
        guard let first = decoder.decodeBytesArrayForKey("s").first else { continue }
        let key = localStickerKey(String(decoding: first.makeData(), as: UTF8.self))
        available.insert(key)
        if keys.contains(key) {
            found[key] = StickerPackItem(decoder: PostboxDecoder(buffer: MemoryBuffer(data: raw.data)))
        }
    }
    return (available, pack.hash, found)
}
