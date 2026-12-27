import Foundation
import SwiftSignalKit
@testable import Postbox

private struct ReverseIndexGuardReference: ReverseIndexReference {
    let id: Int
    let beforeComparison: (() -> Void)?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        rhs.beforeComparison?()
        return lhs.id < rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func decodeArray(_ buffer: MemoryBuffer) -> [Self] {
        []
    }

    static func encodeArray(_ array: [Self]) -> MemoryBuffer {
        MemoryBuffer()
    }
}

func indexGuard(_ name: String, _ box: Postbox) {
    if name == "indexguard_orphan_thread_tag" {
        let actions: [[Any]] = [["orphan-thread-tag", 101], ["all", 101, 3, 6]]
        _ = spacesProbe(["spaces", "lean", actions])
        return
    }
    first(box.transaction { tx in
        let store = tx.postboxImpl!
        switch name {
        case "indexguard_unknown_custom_tag":
            _ = store.leanCustomTag(1)
        case "indexguard_message_id_overflow":
            _ = PostboxImpl.messageId(UInt64(Int32.max) + 1)
        case "indexguard_tag_overflow":
            _ = PostboxImpl.leanTag(UInt64(UInt32.max) + 1)
        case "indexguard_reverse_missing_cache":
            let table = ReverseIndexReferenceTable<ReverseIndexGuardReference>(valueBox: store.valueBox,
                table: ReverseIndexReferenceTable<ReverseIndexGuardReference>.tableSpec(1001), useCaches: true)
            let namespace = ReverseIndexNamespace(nil)
            let token = ValueBoxKey("token")
            table.add(namespace: namespace, reference: ReverseIndexGuardReference(id: 1, beforeComparison: nil), tokens: [token])
            table.add(namespace: namespace, reference: ReverseIndexGuardReference(id: 2, beforeComparison: { table.beforeCommit() }), tokens: [token])
            table.beforeCommit()
        case "indexguard_unordered_missing_update":
            let table = store.unorderedItemListTable
            let itemId = ValueBoxKey("item")
            let foreignTag = ValueBoxKey("tag")
            let key = ValueBoxKey(length: 1 + foreignTag.length + itemId.length)
            key.setUInt8(0, value: 1)
            key.setData(1, value: foreignTag.getData(0, length: foreignTag.length))
            key.setData(1 + foreignTag.length, value: itemId.getData(0, length: itemId.length))
            table.valueBox.set(table.table, key: key, value: MemoryBuffer(data: Data(repeating: 0, count: 8)))
            let wrappedTag = ValueBoxKey(length: foreignTag.length)
            wrappedTag.setData(0, value: Data(repeating: 255, count: foreignTag.length))
            _ = table.difference(tag: UnorderedItemListEntryTag(value: wrappedTag), updatedEntryInfos: [itemId: .init(hashValue: 1)])
        default:
            preconditionFailure(name)
        }
    })
}
