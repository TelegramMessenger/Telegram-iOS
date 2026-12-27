import Foundation
@testable import Postbox
import SwiftSignalKit

private struct ViewlastItem: ItemCollectionItem, ItemCollectionInfo {
    let index: ItemCollectionItemIndex
    let text: String
    let indexKeys: [MemoryBuffer] = []

    init(index: Int32, id: Int64, text: String) {
        self.index = ItemCollectionItemIndex(index: index, id: id)
        self.text = text
    }

    init(decoder: PostboxDecoder) {
        self.init(index: decoder.decodeInt32ForKey("i", orElse: 0),
            id: decoder.decodeInt64ForKey("d", orElse: 0),
            text: decoder.decodeStringForKey("t", orElse: ""))
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(index.index, forKey: "i")
        encoder.encodeInt64(index.id, forKey: "d")
        encoder.encodeString(text, forKey: "t")
    }
}

private let viewlastRegistered: Void = declareEncodable(ViewlastItem.self, f: ViewlastItem.init(decoder:))

private func viewlastWriter() -> Postbox {
    first(openPostbox(basePath: directory, seedConfiguration: seed,
        encryptionParameters: encryption.withForceEncryptionIfNoSet(false), timestampForAbsoluteTimeBasedOperations: 0,
        isMainProcess: false, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true,
        removeDatabaseOnError: false) |> mapToSignal { result -> Signal<Postbox, NoError> in
        switch result {
        case .error: fatalError("view refresh writer could not open Postbox")
        case .upgrading: return .complete()
        case let .postbox(writer):
            return combineLatest(writer.mediaBox.storageBox.totalSize(), writer.mediaBox.cacheStorageBox.totalSize()) |> map { _ in writer }
        }
    })
}

private func viewlastRefresh(before: [Any], after: [Any]) -> [Any] {
    _ = viewlastRegistered
    let collectionNamespace: Int32 = 55
    let watchedCollectionId = ItemCollectionId(namespace: collectionNamespace, id: 8)
    let listId: Int32 = 56
    let cacheId = ItemCacheEntryId(collectionId: 57, key: key("0023"))
    let noticeKey = NoticeEntryKey(namespace: key("00aa"), key: key("37"))
    let keys: [PostboxViewKey] = [
        .cachedItem(cacheId),
        .orderedItemList(id: listId),
        .itemCollectionInfo(id: watchedCollectionId),
        .itemCollectionInfos(namespaces: [collectionNamespace]),
        .itemCollectionIds(namespaces: [collectionNamespace]),
        .notice(key: noticeKey)
    ]

    func write(_ client: Postbox, _ fixture: [Any]) {
        first(client.transaction { tx in
            tx.putItemCacheEntry(id: cacheId, entry: CodableEntry(data: bytes(fixture[0] as! String)))
            let items = (fixture[1] as! [[String]]).map { row in
                OrderedItemListEntry(id: MemoryBuffer(data: bytes(row[0])), contents: CodableEntry(data: bytes(row[1])))
            }
            tx.replaceOrderedItemListItems(collectionId: listId, items: items)
            let collections = (fixture[2] as! [[Any]]).map { row -> (ItemCollectionId, ItemCollectionInfo, [ItemCollectionItem]) in
                let id = row[0] as! Int64
                let text = row[1] as! String
                let info = ViewlastItem(index: 0, id: id, text: text)
                let items = (row[2] as! [Int64]).enumerated().map {
                    ViewlastItem(index: Int32($0.offset), id: $0.element, text: text)
                }
                return (ItemCollectionId(namespace: collectionNamespace, id: id), info, items)
            }
            tx.replaceItemCollections(namespace: collectionNamespace, itemCollections: collections)
            let notice = (fixture[3] as? String).map { CodableEntry(data: bytes($0)) }
            tx.setNoticeEntry(key: noticeKey, value: notice)
        })
    }

    func sample(_ views: [MutablePostboxView]) -> [Any] {
        let cache = views[0].immutableView() as! CachedItemView
        let order = views[1].immutableView() as! OrderedItemListView
        let info = views[2].immutableView() as! ItemCollectionInfoView
        let infos = views[3].immutableView() as! ItemCollectionInfosView
        let ids = views[4].immutableView() as! ItemCollectionIdsView
        let notice = views[5].immutableView() as! LocalNoticeEntryView
        return [
            cache.value.map { hex($0.data) } as Any,
            order.items.map { [hex($0.id.makeData()), hex($0.contents.data)] },
            (info.info as? ViewlastItem)?.text as Any,
            infos.entriesByNamespace[collectionNamespace]!.map { item -> [Any] in
                [item.id.id, (item.info as! ViewlastItem).text, item.count, item.firstItem?.index.id as Any]
            },
            ids.idsByNamespace[collectionNamespace]!.map(\.id).sorted(),
            notice.value.map { hex($0.data) } as Any
        ]
    }

    let writer = viewlastWriter()
    write(box, before)
    let (held, initial, sequence) = first(box.transaction { tx -> ([MutablePostboxView], [Any], Int64) in
        let postbox = tx.postboxImpl!
        let held = keys.map { postboxViewForKey(postbox: postbox, key: $0) }
        return (held, sample(held), tx.externalCommitSequence())
    })
    write(writer, after)
    return first(box.transaction { tx -> [Any] in
        let postbox = tx.postboxImpl!
        let refreshed = held.map { $0.refreshDueToExternalTransaction(postbox: postbox) }
        let fresh = keys.map { postboxViewForKey(postbox: postbox, key: $0) }
        return [tx.externalCommitSequence() - sequence, initial, refreshed, sample(held), sample(fresh), tx.getAllNoticeEntries().count]
    })
}

func viewlastProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "refresh":
        return viewlastRefresh(before: op[2] as! [Any], after: op[3] as! [Any])
    case "key-equality":
        let keys: [PostboxViewKey] = [
            .additionalChatListItems, .synchronizeGroupMessageStats,
            .peerNotificationSettingsBehaviorTimestampView, .peerTimeoutAttributes
        ]
        return keys.map { left in keys.map { left == $0 } }
    default:
        fatalError("unknown final view operation")
    }
}
