import Foundation
import SwiftSignalKit
@testable import Postbox

private struct ListFixtureValue: ItemCollectionInfo, UnorderedItemListTagMetaInfo {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    init(decoder: PostboxDecoder) {
        self.text = decoder.decodeStringForKey("v", orElse: "")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(text, forKey: "v")
    }

    func isEqual(to other: UnorderedItemListTagMetaInfo) -> Bool {
        text == (other as? ListFixtureValue)?.text
    }
}

private struct ListFixtureItem: ItemCollectionItem {
    let index: ItemCollectionItemIndex
    let text: String
    let indexKeys: [MemoryBuffer]

    init(_ raw: [Any]) {
        self.index = ItemCollectionItemIndex(index: raw[0] as! Int32, id: raw[1] as! Int64)
        self.text = raw[2] as! String
        self.indexKeys = (raw[3] as! [String]).map { MemoryBuffer(data: bytes($0)) }
    }

    init(decoder: PostboxDecoder) {
        self.index = ItemCollectionItemIndex(index: decoder.decodeInt32ForKey("i", orElse: 0), id: decoder.decodeInt64ForKey("d", orElse: 0))
        self.text = decoder.decodeStringForKey("v", orElse: "")
        self.indexKeys = decoder.decodeBytesArrayForKey("k")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(index.index, forKey: "i")
        encoder.encodeInt64(index.id, forKey: "d")
        encoder.encodeString(text, forKey: "v")
        encoder.encodeBytesArray(indexKeys, forKey: "k")
    }

    var result: [Any] {
        [index.index, index.id, text, indexKeys.map { hex($0.makeData()) }]
    }
}

private let registerListFixtures: Void = {
    declareEncodable(ListFixtureValue.self, f: ListFixtureValue.init(decoder:))
    declareEncodable(ListFixtureItem.self, f: ListFixtureItem.init(decoder:))
}()

private var listsSubscription: Disposable?
private let listsSnapshots = Atomic<[Any]>(value: [])

private func orderedEntry(_ raw: [String]) -> OrderedItemListEntry {
    OrderedItemListEntry(id: MemoryBuffer(data: bytes(raw[0])), contents: CodableEntry(data: bytes(raw[1])))
}

private func orderedResult(_ entry: OrderedItemListEntry) -> [String] {
    [hex(entry.id.makeData()), hex(entry.contents.data)]
}

private func cacheResult(_ entry: CodableEntry?) -> Any {
    entry.map { hex($0.data) as Any } ?? NSNull()
}

private func listKeyHex(_ value: ValueBoxKey) -> String {
    hex(value.getData(0, length: value.length))
}

private func unorderedResult(_ entry: UnorderedItemListEntry) -> [Any] {
    [listKeyHex(entry.id), entry.info.hashValue, (entry.contents as! ListFixtureValue).text]
}

private func unorderedResults(_ entries: [UnorderedItemListEntry]) -> [[Any]] {
    entries.sorted { listKeyHex($0.id) < listKeyHex($1.id) }.map(unorderedResult)
}

private func itemResult(_ item: ItemCollectionItem) -> [Any] {
    (item as! ListFixtureItem).result
}

private func optionalItem(_ item: ItemCollectionItem?) -> Any {
    item.map { itemResult($0) as Any } ?? NSNull()
}

private func infoResult(_ info: ItemCollectionInfo?) -> Any {
    (info as? ListFixtureValue).map { $0.text as Any } ?? NSNull()
}

private func windowResult(_ view: ItemCollectionsView) -> [Any] {
    func entry(_ value: ItemCollectionViewEntry) -> [Any] {
        let index = value.index
        return [index.collectionIndex, index.collectionId.namespace, index.collectionId.id, itemResult(value.item)]
    }
    return [
        view.orderedItemListsViews.map { $0.items.map(orderedResult) },
        view.collectionInfos.map { id, info, item -> [Any] in [id.namespace, id.id, infoResult(info), optionalItem(item)] },
        view.entries.map(entry),
        view.lower.map { entry($0) as Any } ?? NSNull(),
        view.higher.map { entry($0) as Any } ?? NSNull()
    ]
}

private func listsViewKey(_ raw: [Any]) -> PostboxViewKey {
    switch raw[0] as! String {
    case "ordered":
        return .orderedItemList(id: raw[1] as! Int32)
    case "cache":
        return .cachedItem(ItemCacheEntryId(collectionId: raw[1] as! Int8, key: key(raw[2] as! String)))
    case "info":
        return .itemCollectionInfo(id: ItemCollectionId(namespace: raw[1] as! Int32, id: raw[2] as! Int64))
    case "infos":
        return .itemCollectionInfos(namespaces: raw[1] as! [Int32])
    case "ids":
        return .itemCollectionIds(namespaces: raw[1] as! [Int32])
    default:
        fatalError("unknown lists view")
    }
}

private func listsViewResult(_ value: PostboxView, _ selector: PostboxViewKey) -> Any {
    switch selector {
    case .orderedItemList:
        return (value as! OrderedItemListView).items.map(orderedResult)
    case .cachedItem:
        return cacheResult((value as! CachedItemView).value)
    case .itemCollectionInfo:
        return infoResult((value as! ItemCollectionInfoView).info)
    case let .itemCollectionInfos(namespaces):
        let infos = (value as! ItemCollectionInfosView).entriesByNamespace
        return namespaces.map { namespace in
            infos[namespace]!.map { row -> [Any] in [row.id.id, infoResult(row.info), row.count, optionalItem(row.firstItem)] }
        }
    case let .itemCollectionIds(namespaces):
        let ids = (value as! ItemCollectionIdsView).idsByNamespace
        return namespaces.map { ids[$0]!.sorted().map { $0.id } }
    default:
        fatalError("unknown lists view")
    }
}

func listsProbe(_ op: [Any]) -> [Any] {
    _ = registerListFixtures
    switch op[1] as! String {
    case "watch":
        listsSubscription?.dispose()
        barrier()
        _ = listsSnapshots.swap([])
        let selectors = (op[2] as! [[Any]]).map(listsViewKey)
        listsSubscription = box.combinedView(keys: selectors).start(next: { combined in
            let values = selectors.map { listsViewResult(combined.views[$0]!, $0) }
            _ = listsSnapshots.modify { $0 + [values] }
        })
        barrier()
        return listsSnapshots.swap([])
    case "window", "watchWindow":
        let ids = op[2] as! [Int32]
        let namespaces = op[3] as! [Int32]
        let anchor = (op[4] as? [Any]).map { raw in
            ItemCollectionViewEntryIndex(collectionIndex: 0,
                collectionId: ItemCollectionId(namespace: raw[0] as! Int32, id: raw[1] as! Int64),
                itemIndex: ItemCollectionItemIndex(index: raw[2] as! Int32, id: raw[3] as! Int64))
        }
        let signal = box.itemCollectionsView(orderedItemListCollectionIds: ids, namespaces: namespaces, aroundIndex: anchor, count: op[5] as! Int)
        if op[1] as! String == "window" {
            return [windowResult(first(signal))]
        }
        listsSubscription?.dispose()
        barrier()
        _ = listsSnapshots.swap([])
        listsSubscription = signal.start(next: { view in
            _ = listsSnapshots.modify { $0 + [windowResult(view)] }
        })
        barrier()
        return listsSnapshots.swap([])
    case "stop":
        listsSubscription?.dispose()
        listsSubscription = nil
        barrier()
        return listsSnapshots.swap([])
    case "drain":
        barrier()
        return listsSnapshots.swap([])
    case "tx":
        return first(box.transaction { tx -> [Any] in
            var reads: [Any] = []
            for raw in op.dropFirst(2) {
                let a = raw as! [Any]
                func collection() -> Int32 { a[1] as! Int32 }
                func itemId() -> MemoryBuffer { MemoryBuffer(data: bytes(a[2] as! String)) }
                func tag() -> UnorderedItemListEntryTag { UnorderedItemListEntryTag(value: key(a[1] as! String)) }
                func cacheId() -> ItemCacheEntryId {
                    ItemCacheEntryId(collectionId: a[1] as! Int8, key: key(a[2] as! String))
                }
                func collectionId() -> ItemCollectionId { ItemCollectionId(namespace: collection(), id: a[2] as! Int64) }
                switch a[0] as! String {
                case "orderedReplace":
                    tx.replaceOrderedItemListItems(collectionId: collection(), items: (a[2] as! [[String]]).map(orderedEntry))
                case "orderedFront":
                    tx.addOrMoveToFirstPositionOrderedItemListItem(collectionId: collection(), item: orderedEntry(a[2] as! [String]), removeTailIfCountExceeds: a[3] as? Int)
                case "orderedUpdate":
                    tx.updateOrderedItemListItem(collectionId: collection(), itemId: itemId(), item: CodableEntry(data: bytes(a[3] as! String)))
                case "orderedRemove":
                    tx.removeOrderedItemListItem(collectionId: collection(), itemId: itemId())
                case "orderedGet":
                    reads.append(tx.getOrderedItemListItem(collectionId: collection(), itemId: itemId()).map { orderedResult($0) as Any } ?? NSNull())
                case "orderedIds":
                    reads.append(tx.getOrderedListItemIds(collectionId: collection()).map { hex($0.makeData()) })
                case "orderedItems":
                    reads.append(tx.getOrderedListItems(collectionId: collection()).map(orderedResult))
                case "unorderedApply":
                    let updated = (a[4] as! [[Any]]).map { item in
                        UnorderedItemListEntry(id: key(item[0] as! String), info: UnorderedItemListEntryInfo(hashValue: item[1] as! Int64), contents: ListFixtureValue(item[2] as! String))
                    }
                    reads.append(tx.unorderedItemListApplyDifference(tag: tag(), previousInfo: (a[2] as? String).map(ListFixtureValue.init),
                        updatedInfo: ListFixtureValue(a[3] as! String), setItems: updated, removeItemIds: (a[5] as! [String]).map(key)))
                case "unorderedScan":
                    var entries: [UnorderedItemListEntry] = []
                    tx.unorderedItemListScan(tag: tag()) { entries.append($0) }
                    reads.append(unorderedResults(entries))
                case "unorderedDiff":
                    var proposed: [ValueBoxKey: UnorderedItemListEntryInfo] = [:]
                    for row in a[2] as! [[Any]] {
                        proposed[key(row[0] as! String)] = UnorderedItemListEntryInfo(hashValue: row[1] as! Int64)
                    }
                    let diff = tx.unorderedItemListDifference(tag: tag(), updatedEntryInfos: proposed)
                    let meta = (diff.metaInfo as? ListFixtureValue).map { $0.text as Any } ?? NSNull()
                    reads.append([meta, diff.added.map(listKeyHex).sorted(), unorderedResults(diff.removed), unorderedResults(diff.updated)] as [Any])
                case "cachePut":
                    tx.putItemCacheEntry(id: cacheId(), entry: CodableEntry(data: bytes(a[3] as! String)))
                case "cacheGet":
                    reads.append(cacheResult(tx.retrieveItemCacheEntry(id: cacheId())))
                case "cacheRemove":
                    tx.removeItemCacheEntry(id: cacheId())
                case "cacheClear":
                    tx.clearItemCacheCollection(collectionId: a[1] as! Int8)
                case "collectionsReplace":
                    let groups = (a[2] as! [[Any]]).map { row -> (ItemCollectionId, ItemCollectionInfo, [ItemCollectionItem]) in
                        (ItemCollectionId(namespace: collection(), id: row[0] as! Int64),
                            ListFixtureValue(row[1] as! String), (row[2] as! [[Any]]).map(ListFixtureItem.init))
                    }
                    tx.replaceItemCollections(namespace: collection(), itemCollections: groups)
                case "collectionInfosReplace":
                    let infos = (a[2] as! [[Any]]).map { row -> (ItemCollectionId, ItemCollectionInfo) in
                        (ItemCollectionId(namespace: collection(), id: row[0] as! Int64), ListFixtureValue(row[1] as! String))
                    }
                    tx.replaceItemCollectionInfos(namespace: collection(), itemCollectionInfos: infos)
                case "collectionItemsReplace":
                    tx.replaceItemCollectionItems(collectionId: collectionId(), items: (a[3] as! [[Any]]).map(ListFixtureItem.init))
                case "collectionRemove":
                    tx.removeItemCollection(collectionId: collectionId())
                case "collectionInfo":
                    reads.append(infoResult(tx.getItemCollectionInfo(collectionId: collectionId())))
                case "collectionInfos":
                    reads.append(tx.getItemCollectionsInfos(namespace: collection()).map { id, info -> [Any] in [id.id, infoResult(info)] })
                case "collectionItems":
                    reads.append(tx.getItemCollectionItems(collectionId: collectionId()).map(itemResult))
                case "collections":
                    reads.append(tx.getCollectionsItems(namespace: collection()).map { id, info, items -> [Any] in
                        [id.id, infoResult(info), items.map(itemResult)]
                    })
                case "collection":
                    if let (info, items) = tx.getItemCollectionInfoItems(namespace: collection(), id: collectionId()) {
                        reads.append([infoResult(info), items.map(itemResult)] as [Any])
                    } else {
                        reads.append(NSNull())
                    }
                case "collectionSearch":
                    let keys = (a[3] as! [String]).map(key)
                    let query: ItemCollectionSearchQuery
                    switch a[2] as! String {
                    case "exact": query = .exact(keys[0])
                    case "matching": query = .matching(keys)
                    case "any": query = .any(keys)
                    default: fatalError("unknown collection search")
                    }
                    reads.append(tx.searchItemCollection(namespace: collection(), query: query).map(itemResult))
                default:
                    fatalError("unknown lists action")
                }
            }
            return reads
        })
    default:
        fatalError("unknown lists operation")
    }
}
