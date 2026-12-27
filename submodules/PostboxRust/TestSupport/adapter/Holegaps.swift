import Foundation
import SwiftSignalKit
@testable import Postbox

private func holegapsSeed(_ peer: PeerId, _ tag: MessageTags) -> SeedConfiguration {
    SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
        messageHoles: [peer.namespace: [0: [tag]]], upgradedMessageHoles: [peer.namespace: [0: [tag]]],
        messageThreadHoles: seed.messageThreadHoles, existingMessageTags: tag, messageTagsWithSummary: [],
        existingGlobalMessageTags: [], peerNamespacesRequiringMessageTextIndex: [],
        peerSummaryCounterTags: seed.peerSummaryCounterTags, peerSummaryIsThreadBased: seed.peerSummaryIsThreadBased,
        additionalChatListIndexNamespace: nil, messageNamespacesRequiringGroupStatsValidation: [],
        defaultMessageNamespaceReadStates: [:], chatMessagesNamespaces: [0],
        getGlobalNotificationSettings: seed.getGlobalNotificationSettings,
        defaultGlobalNotificationSettings: seed.defaultGlobalNotificationSettings,
        mergeMessageAttributes: seed.mergeMessageAttributes, decodeMessageThreadInfo: seed.decodeMessageThreadInfo,
        decodeAutoremoveTimeout: seed.decodeAutoremoveTimeout, decodeDisplayPeerAsRegularChat: seed.decodeDisplayPeerAsRegularChat,
        isPeerUpgradeMessage: seed.isPeerUpgradeMessage, automaticThreadIndexInfo: seed.automaticThreadIndexInfo,
        customTagsFromAttributes: seed.customTagsFromAttributes, displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics"))
}

private func holegapsRanges(_ ranges: [ClosedRange<Int32>]) -> [[Int32]] {
    ranges.map { [$0.lowerBound, $0.upperBound] }
}

func holegapsProbe(_ op: [Any]) -> [Any] {
    let peer = PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(517))
    let tag = MessageTags(rawValue: 4)
    let id = MessageId(peerId: peer, namespace: 0, id: 25)
    return first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        var operations: [MessageHistoryIndexHoleOperationKey: [MessageHistoryIndexHoleOperation]] = [:]
        switch op[1] as! String {
        case "upgrade":
            let base = db.messageHistoryHoleIndexTable
            base.remove(peerId: peer, namespace: 0, space: .everywhere, range: 10...20, operations: &operations)
            let updated = MessageHistoryHoleIndexTable(valueBox: db.valueBox, table: base.table, useCaches: true,
                metadataTable: base.metadataTable, seedConfiguration: holegapsSeed(peer, tag))
            func list(_ space: MessageHistoryHoleSpace) -> [[Int32]] {
                holegapsRanges(updated.debugList(peerId: peer, namespace: 0, space: space))
            }
            let before = list(.tag(tag))
            let namespaces = updated.existingNamespaces(peerId: peer, holeSpace: .tag(tag)).sorted()
            let seeded = list(.tag(tag))
            updated.remove(peerId: peer, namespace: 0, space: .tag(tag), range: 8...15, operations: &operations)
            updated.add(peerId: peer, namespace: 0, space: .everywhere, range: -4...0, operations: &operations)
            let keys = updated.peerNamespaces(space: .tag(tag)).filter { $0.peerId == peer }.map { $0.namespace }.sorted()
            return [before, namespaces, seeded, list(.everywhere), list(.tag(tag)), keys]
        case "thread":
            let base = db.messageHistoryThreadHoleIndexTable
            let table = MessageHistoryThreadHoleIndexTable(valueBox: db.valueBox, table: base.table, useCaches: true,
                metadataTable: base.metadataTable, seedConfiguration: holegapsSeed(peer, tag))
            let view = MutableMessageHistoryThreadHolesView(postbox: db, peerId: peer, threadId: 88, namespace: 0)
            func list(_ space: MessageHistoryHoleSpace) -> [[Int32]] {
                holegapsRanges(table.debugList(peerId: peer, threadId: 88, namespace: 0, space: space))
            }
            table.remove(peerId: peer, threadId: 88, namespace: 0, space: .tag(tag), range: 1...Int32.max - 1, operations: &operations)
            table.remove(peerId: peer, threadId: 88, namespace: 0, space: .everywhere, range: 1...Int32.max - 1, operations: &operations)
            for range in [2...4, 9...10, 17...20, -3...0] as [ClosedRange<Int32>] {
                table.add(peerId: peer, threadId: 88, namespace: 0, space: .everywhere, range: range, operations: &operations)
            }
            let closest = table.closest(peerId: peer, threadId: 88, namespace: 0, space: .tag(tag), range: 6...8)
            let changed = view.refreshDueToExternalTransaction(postbox: db)
            let snapshot = MessageHistoryThreadHolesView(view)
            return [list(.everywhere), list(.tag(tag)), Array(closest), changed, snapshot.holes?.count as Any,
                view.refreshDueToExternalTransaction(postbox: db)]
        case "write", "read":
            let anchors = db.messageHistoryAnchorTable
            if op[1] as! String == "write" {
                anchors.set(peerId: peer, namespace: 0, anchor: .none)
                anchors.set(peerId: peer, namespace: 1, anchor: .id(16385))
            }
            return (0...2).map { namespace -> Any in
                switch anchors.get(peerId: peer, namespace: Int32(namespace)) {
                case nil: return "missing"
                case .some(.none): return "none"
                case let .some(.id(value)): return value
                }
            }
        case "external":
            let hole = MessageHistoryViewHole.peer(MessageHistoryViewPeerHole(peerId: peer, namespace: 0, threadId: 88))
            let direction = MessageHistoryViewRelativeHoleDirection.aroundId(id)
            let mutable = MutableMessageHistoryExternalHolesView()
            func item(_ count: Int) -> MessageHistoryExternalHolesViewEntry {
                MessageHistoryExternalHolesViewEntry(hole: hole, direction: direction, count: count)
            }
            var changes = [mutable.update([]), mutable.update([item(2), item(5)])]
            let original = MessageHistoryExternalHolesView(mutable)
            changes.append(mutable.update([item(5), item(2)]))
            changes.append(mutable.update([item(5)]))
            let reduced = MessageHistoryExternalHolesView(mutable)
            changes.append(mutable.update([]))
            return [changes, original.entries.map { $0.count }.sorted(), reduced.entries.map { $0.count },
                MessageHistoryExternalHolesView(mutable).entries.count]
        case "describe":
            let hole = MessageHistoryViewHole.peer(MessageHistoryViewPeerHole(peerId: peer, namespace: 0, threadId: nil))
            let direction = MessageHistoryViewRelativeHoleDirection.aroundId(id)
            let buf = MemoryBuffer(data: Data([0x04, 0xca]))
            let spaces: [MessageHistoryHoleOperationSpace] = [.everywhere, .tag(tag), .customTag(buf, nil), .customTag(buf, tag)]
            let entry = MessageHistoryHolesViewEntry(hole: hole, direction: direction, space: spaces[3], count: 15, userId: 7)
            let interest = MessageOfInterestHole(hole: hole, direction: direction)
            let older = ChatListHole(index: MessageIndex(id: id, timestamp: 90))
            let later = ChatListHole(index: MessageIndex(id: id, timestamp: 91))
            let list = MutableAllChatListHolesView(postbox: db, groupId: .root)
            let preload = MutableMessageOfInterestHolesView(postbox: db, location: .peer(peerId: peer, threadId: nil), namespace: 0, count: 5)
            return [spaces.map { $0.description }, entry.description, interest.description, older.description,
                older < later, later < older, older < older, list.refreshDueToExternalTransaction(postbox: db),
                preload.refreshDueToExternalTransaction(postbox: db)]
        default: fatalError()
        }
    })
}
