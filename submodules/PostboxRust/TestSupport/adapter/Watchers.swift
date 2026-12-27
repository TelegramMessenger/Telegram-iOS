import Foundation
@testable import Postbox
import SwiftSignalKit

private var watcherHandles: [String: Disposable] = [:]
private let watcherSnapshots = Atomic<[String: [Any]]>(value: [:])

private func watcherMessageId(_ id: MessageId) -> [Int64] {
    [id.peerId.toInt64(), Int64(id.namespace), Int64(id.id)]
}

private func watcherTag(_ fields: [Any]) -> HistoryViewInputTag? {
    if let customTag = fields.first as? String {
        let regularTag = (fields.dropFirst().first as? NSNumber).map { MessageTags(rawValue: $0.uint32Value) }
        return .customTag(MemoryBuffer(data: bytes(customTag)), regularTag)
    }
    return (fields.first as? NSNumber).map { .tag(MessageTags(rawValue: $0.uint32Value)) }
}

private func watcherHistoryRow(_ entry: MessageHistoryHolesViewEntry) -> [Any] {
    guard case let .peer(hole) = entry.hole else { fatalError("unknown history hole") }
    let direction: [Any]
    switch entry.direction {
    case let .range(start, end): direction = ["range", watcherMessageId(start), watcherMessageId(end)]
    case let .aroundId(id): direction = ["around", watcherMessageId(id)]
    }
    let space: [Any]
    switch entry.space {
    case .everywhere: space = []
    case let .tag(mask): space = [mask.rawValue]
    case let .customTag(tag, mask): space = [hex(tag.makeData()), mask?.rawValue as Any]
    }
    return [hole.peerId.toInt64(), hole.namespace, hole.threadId as Any, direction, space, entry.count, entry.userId as Any]
}

private func watcherSort(_ rows: [[Any]]) -> [[Any]] {
    rows.map { ($0, try! JSONSerialization.data(withJSONObject: $0)) }
        .sorted { $0.1.lexicographicallyPrecedes($1.1) }
        .map { $0.0 }
}

private func watcherStart(_ op: [Any], label: String) -> Disposable {
    func record(_ value: Any) {
        _ = watcherSnapshots.modify { current in
            var next = current
            next[label, default: []].append(value)
            return next
        }
    }

    switch op[2] as! String {
    case "historyHoles":
        return box.messageHistoryHolesView().start(next: { record(watcherSort($0.entries.map(watcherHistoryRow))) })
    case "chatHoles":
        return box.chatListHolesView().start(next: { view in
            let entries = view.entries.sorted {
                ($0.groupId.rawValue, $0.hole.index) < ($1.groupId.rawValue, $1.hole.index)
            }
            record(entries.map { entry in
                [Int64(entry.groupId.rawValue)] + watcherMessageId(entry.hole.index.id) + [Int64(entry.hole.index.timestamp)]
            })
        })
    case "topicHoles":
        return box.forumTopicListHolesView().start(next: { view in
            record(watcherSort(view.entries.map { entry in
                let index = entry.index.map { [Int64($0.timestamp), $0.threadId, Int64($0.messageId)] }
                return [entry.peerId.toInt64(), index as Any]
            }))
        })
    case "history":
        let peer = PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(op[4] as! Int64))
        let anchor: HistoryViewInputAnchor = (op[6] as? Int32).map {
            .message(MessageId(peerId: peer, namespace: 0, id: $0))
        } ?? .upperBound
        return box.aroundMessageHistoryViewForLocation(.peer(peerId: peer, threadId: op[5] as? Int64),
            anchor: anchor, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 12,
            trackHoles: op[7] as! Bool, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [],
            tag: watcherTag(op[8] as! [Any]), appendMessagesFromTheSameGroup: false,
            namespaces: .just([0]), orderStatistics: []).start()
    case "chat", "chatRows":
        let recordsRows = op[2] as! String == "chatRows"
        let group = PeerGroupId(rawValue: op[4] as! Int32)
        var predicate: ChatListFilterPredicate?
        if recordsRows && op[5] as! Bool {
            predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [],
                messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in true })
        }
        return box.tailChatListView(groupId: group, filterPredicate: predicate, count: 12, summaryComponents: .init())
            .start(next: { view, _ in
                if recordsRows {
                    record(view.entries.compactMap { entry -> Int64? in
                        guard case let .MessageEntry(row) = entry else { return nil }
                        return row.renderedPeer.peerId.toInt64()
                    }.sorted())
                }
            })
    case "forum", "saved":
        let peer = PeerId(op[4] as! Int64)
        let key: PostboxViewKey = op[2] as! String == "forum"
            ? .messageHistoryThreadIndex(id: peer, summaryComponents: .init())
            : .savedMessagesIndex(peerId: peer)
        return box.combinedView(keys: [key]).start()
    default:
        fatalError("unknown watcher view")
    }
}

func watchersProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "watch":
        let label = op[3] as! String
        watcherHandles.removeValue(forKey: label)?.dispose()
        watcherHandles[label] = watcherStart(op, label: label)
    case "hide":
        let label = op[2] as! String
        watcherHandles.removeValue(forKey: label)?.dispose()
        watcherHandles[label] = box.addHiddenChatIds(peerIds: (op[3] as! [Int64]).map(PeerId.init))
    case "stop":
        watcherHandles.removeValue(forKey: op[2] as! String)?.dispose()
    case "historyTx":
        _ = holesProbe(["holes", "tx"] + op.dropFirst(2))
    case "chatTx":
        _ = chatsProbe(["chats", "tx"] + op.dropFirst(2))
    case "boundary":
        let peer = PeerId(op[2] as! Int64)
        let state = (op[5] as? Int32).map { message in
            StoredPeerThreadCombinedState(data: CodableEntry(data: Data()),
                validIndexBoundary: .init(timestamp: op[3] as! Int32, threadId: op[4] as! Int64, messageId: message))
        }
        first(box.transaction { $0.setPeerThreadCombinedState(peerId: peer, state: state) })
    default:
        fatalError("unknown watchers operation")
    }
    barrier()
    return [watcherSnapshots.swap([:])]
}
