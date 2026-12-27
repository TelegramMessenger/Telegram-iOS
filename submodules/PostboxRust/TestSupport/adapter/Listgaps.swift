import Foundation
import SwiftSignalKit
@testable import Postbox

private struct ListgapsItem: ItemCollectionItem, ItemCollectionInfo {
    let index: ItemCollectionItemIndex
    let text: String
    let indexKeys: [MemoryBuffer] = []

    init(index: Int32, id: Int64, text: String) {
        self.index = ItemCollectionItemIndex(index: index, id: id)
        self.text = text
    }

    init(decoder: PostboxDecoder) {
        self.init(index: decoder.decodeInt32ForKey("i", orElse: 0),
            id: decoder.decodeInt64ForKey("d", orElse: 0), text: decoder.decodeStringForKey("v", orElse: ""))
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(index.index, forKey: "i")
        encoder.encodeInt64(index.id, forKey: "d")
        encoder.encodeString(text, forKey: "v")
    }

    var fields: [Any] { [index.index, index.id, text] }
}

private let listgapsRegister: Void = declareEncodable(ListgapsItem.self, f: ListgapsItem.init(decoder:))

private func listgapsId(_ raw: [Any]) -> ItemCollectionId {
    ItemCollectionId(namespace: raw[0] as! Int32, id: raw[1] as! Int64)
}

private func listgapsIdFields(_ id: ItemCollectionId) -> [Any] { [id.namespace, id.id] }

private func listgapsTable(_ body: (SqliteValueBox) -> [Any]) -> [Any] {
    let queue = Queue(name: "postbox-listgaps")
    let root = directory + "/listgaps-" + UUID().uuidString
    defer { try? FileManager.default.removeItem(atPath: root) }
    var reads: [Any] = []
    queue.sync {
        let db = SqliteValueBox(basePath: root, queue: queue, isTemporary: true, isReadOnly: false,
            useCaches: false, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        defer { db.internalClose() }
        db.begin()
        reads = body(db)
        db.commit()
    }
    return reads
}

private func listgapsNamespace(_ op: [Any]) -> [Any] {
    listgapsTable { db in
        let reverse = ReverseIndexReferenceTable<ItemCollectionItemReverseIndexReference>(
            valueBox: db, table: ReverseIndexReferenceTable<ItemCollectionItemReverseIndexReference>.tableSpec(36), useCaches: false)
        let items = ItemCollectionItemTable(valueBox: db, table: ItemCollectionItemTable.tableSpec(22),
            useCaches: false, reverseIndexTable: reverse)
        for row in op[2] as! [[Any]] {
            let values = (row[2] as! [[Any]]).map { raw in
                ListgapsItem(index: raw[0] as! Int32, id: raw[1] as! Int64, text: raw[2] as! String)
            }
            items.replaceItems(collectionId: listgapsId(row), items: values)
        }
        return (op[3] as! [Int32]).map { namespace in
            let groups = items.getItems(namespace: namespace)
            return groups.keys.sorted().map { id -> [Any] in
                [id.id, groups[id]!.map { ($0 as! ListgapsItem).fields }]
            }
        }
    }
}

private func listgapsOrderedIntegrity(_ op: [Any]) -> [Any] {
    listgapsTable { db in
        let indexSpec = OrderedItemListIndexTable.tableSpec(37)
        let orderedSpec = OrderedItemListTable.tableSpec(38)
        let index = OrderedItemListIndexTable(valueBox: db, table: indexSpec, useCaches: false)
        let table = OrderedItemListTable(valueBox: db, table: orderedSpec, useCaches: false, indexTable: index)
        let collection = op[2] as! Int32
        let entry = OrderedItemListEntry(id: MemoryBuffer(data: bytes(op[3] as! String)),
            contents: CodableEntry(data: bytes(op[4] as! String)))
        var operations: [Int32: [OrderedItemListOperation]] = [:]
        table.replaceItems(collectionId: collection, items: [entry], operations: &operations)
        let before = table.testIntegrity(collectionId: collection)
        index.remove(collectionId: collection, id: entry.id)
        let noContents = table.testIntegrity(collectionId: collection)
        index.set(collectionId: collection, id: entry.id, content: entry.contents)

        let backlink = ValueBoxKey(length: 5 + entry.id.length)
        backlink.setUInt8(0, value: 1)
        backlink.setInt32(1, value: collection)
        backlink.setData(5, value: entry.id.makeData())
        let original = db.get(orderedSpec, key: backlink)!.makeData()
        db.remove(orderedSpec, key: backlink, secure: false)
        let noBacklink = table.testIntegrity(collectionId: collection)
        db.set(orderedSpec, key: backlink, value: MemoryBuffer(data: bytes(op[5] as! String)))
        let badOffset = table.testIntegrity(collectionId: collection)
        db.set(orderedSpec, key: backlink, value: MemoryBuffer(data: original))
        return [before, noContents, noBacklink, badOffset, table.testIntegrity(collectionId: collection)]
    }
}

private func listgapsCache(_ actions: [[Any]]) -> [Any] {
    let cache = GenerationalCache<String, Int>()
    var reads: [Any] = []
    for a in actions {
        switch a[0] as! String {
        case "set": cache[a[1] as! String] = a[2] as? Int
        case "get": reads.append(cache[a[1] as! String] as Any)
        case "age": cache.age()
        case "clear": cache.removeAll()
        case "stats": reads.append([cache.count, cache.isEmpty] as [Any])
        default: fatalError("unknown generation action")
        }
    }
    return reads
}

private func listgapsOpen() -> Postbox {
    first(openPostbox(basePath: directory + "/listgaps-external", seedConfiguration: seed,
        encryptionParameters: encryption.withForceEncryptionIfNoSet(false), timestampForAbsoluteTimeBasedOperations: 0,
        isMainProcess: false, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true,
        removeDatabaseOnError: false) |> mapToSignal { result -> Signal<Postbox, NoError> in
        switch result {
        case .error: fatalError("list store open failed")
        case .upgrading: return .complete()
        case let .postbox(db):
            return combineLatest(db.mediaBox.storageBox.totalSize(), db.mediaBox.cacheStorageBox.totalSize()) |> map { _ in db }
        }
    })
}

private func listgapsExternal(_ op: [Any]) -> [Any] {
    let collection = listgapsId(op[2] as! [Any])
    let cacheId = ItemCacheEntryId(collectionId: 12, key: key(op[3] as! String))
    let orderedId: Int32 = 33
    let keys: [PostboxViewKey] = [
        .cachedItem(cacheId), .orderedItemList(id: orderedId),
        .itemCollectionInfo(id: collection), .itemCollectionInfos(namespaces: [collection.namespace]),
        .itemCollectionIds(namespaces: [collection.namespace])
    ]
    let reader = listgapsOpen()
    let writer = listgapsOpen()
    func write(_ client: Postbox, _ row: [Any]) {
        let label = row[2] as! String
        first(client.transaction { tx -> Void in
            tx.putItemCacheEntry(id: cacheId, entry: CodableEntry(data: bytes(row[0] as! String)))
            tx.replaceOrderedItemListItems(collectionId: orderedId, items: [
                OrderedItemListEntry(id: MemoryBuffer(data: bytes(row[1] as! String)),
                    contents: CodableEntry(data: bytes(row[0] as! String)))
            ])
            let item = ListgapsItem(index: 0, id: row[3] as! Int64, text: label)
            tx.replaceItemCollections(namespace: collection.namespace, itemCollections: [(collection, item, [item])])
        })
    }
    func sample(_ combined: CombinedView) -> [Any] {
        let cache = (combined.views[keys[0]] as! CachedItemView).value?.data
        let order = (combined.views[keys[1]] as! OrderedItemListView).items.map { hex($0.id.makeData()) }
        let info = (combined.views[keys[2]] as! ItemCollectionInfoView).info as? ListgapsItem
        let infos = (combined.views[keys[3]] as! ItemCollectionInfosView).entriesByNamespace[collection.namespace]!
        let ids = (combined.views[keys[4]] as! ItemCollectionIdsView).idsByNamespace[collection.namespace]!
        return [
            cache.map(hex) as Any, order, info?.text as Any,
            infos.map { item -> [Any] in [item.id.id, item.count, (item.firstItem as? ListgapsItem)?.fields as Any] },
            ids.sorted().map { $0.id }
        ]
    }
    write(reader, op[4] as! [Any])
    let snapshots = Atomic<[[Any]]>(value: [])
    let subscription = reader.combinedView(keys: keys).start(next: { view in
        _ = snapshots.modify { $0 + [sample(view)] }
    })
    defer { subscription.dispose() }
    let before = first(reader.transaction { $0.externalCommitSequence() })
    let initial = snapshots.swap([])
    first(reader.transaction { tx in
        tx.setPreferencesEntry(key: ValueBoxKey("listgaps-unrelated"), value: PreferencesEntry(data: Data([0])))
    })
    write(writer, op[5] as! [Any])
    let after = first(reader.transaction { $0.externalCommitSequence() })
    let updates = snapshots.swap([])
    return [initial, after > before, updates, sample(first(reader.combinedView(keys: keys)))]
}

func listgapsProbe(_ op: [Any]) -> [Any] {
    _ = listgapsRegister
    switch op[1] as! String {
    case "collection-id":
        let input = (op[2] as! [[Any]]).map(listgapsId)
        let buffer = WriteBuffer()
        ItemCollectionId.encodeArrayToBuffer(input, buffer: buffer)
        let encoded = buffer.makeData()
        let decoded = ItemCollectionId.decodeArrayFromBuffer(ReadBuffer(data: bytes(op[3] as! String)))
        let bounds = input.map { ItemCollectionViewEntryIndex.lowerBound(collectionIndex: op[4] as! Int32, collectionId: $0) }
        return [hex(encoded), decoded.map(listgapsIdFields), bounds.sorted().map { bound -> [Any] in
            [bound.collectionIndex, bound.collectionId.namespace, bound.collectionId.id, bound.itemIndex.index, bound.itemIndex.id]
        }]
    case "cache-meta":
        return (op[2] as! [String]).map { value -> [Any] in
            let state = ItemCacheCollectionState(decoder: PostboxDecoder(buffer: ReadBuffer(data: bytes(value))))
            let encoder = PostboxEncoder()
            state.encode(encoder)
            return [state.nextAccessIndex, hex(encoder.makeData())]
        }
    case "generation": return listgapsCache(op[2] as! [[Any]])
    case "namespace": return listgapsNamespace(op)
    case "ordered-integrity": return listgapsOrderedIntegrity(op)
    case "external": return listgapsExternal(op)
    default: fatalError("unknown list diagnostic")
    }
}
