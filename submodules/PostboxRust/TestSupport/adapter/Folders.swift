import Foundation
import SwiftSignalKit
@testable import Postbox

final class ProbeFolderItem: AdditionalChatListItem {
    static let register: Void = declareEncodable(ProbeFolderItem.self, f: { ProbeFolderItem(decoder: $0) })
    let peerId: PeerId
    let includeIfNoHistory: Bool

    init(_ values: [Any]) {
        peerId = PeerId(values[0] as! Int64)
        includeIfNoHistory = values[1] as! Bool
    }

    init(decoder: PostboxDecoder) {
        peerId = PeerId(decoder.decodeInt64ForKey("p", orElse: 0))
        includeIfNoHistory = decoder.decodeBoolForKey("h", orElse: false)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(peerId.toInt64(), forKey: "p")
        encoder.encodeBool(includeIfNoHistory, forKey: "h")
    }

    func isEqual(to other: AdditionalChatListItem) -> Bool {
        peerId == other.peerId && includeIfNoHistory == other.includeIfNoHistory
    }
}

private var folderSubscription: Disposable?
private let folderSnapshots = Atomic<[Any]>(value: [])

private func folderItems(_ items: [AdditionalChatListItem]) -> [[Any]] {
    items.map { [$0.peerId.toInt64(), $0.includeIfNoHistory] }
}

private func folderPredicate(_ mode: String, _ options: [[Int64]]) -> ChatListFilterPredicate? {
    if mode == "all" { return nil }
    let groups = options[3].map { PeerGroupId(rawValue: Int32($0)) }
    return ChatListFilterPredicate(includePeerIds: Set(options[0].map(PeerId.init)),
        excludePeerIds: Set(options[1].map(PeerId.init)), pinnedPeerIds: options[2].map(PeerId.init),
        messageCounterKind: mode == "attention" ? .mention : nil,
        includeAdditionalPeerGroupIds: groups, include: { _, _, unread, contact, counted in
            switch mode {
            case "contacts": return contact
            case "attention": return unread || counted == true
            case "unread": return unread
            case "manual": return false
            default: fatalError("unknown folder predicate")
            }
        })
}

private func folderRows(_ view: ChatListView, _ mode: String) -> [[Any]] {
    if mode == "extras" {
        return view.additionalItemEntries.map { item -> [Any] in
            guard case let .MessageEntry(data) = item.entry else { return [] }
            return [item.info.peerId.toInt64(), item.info.includeIfNoHistory, data.messages.first?.id.id as Any]
        }
    }
    return view.entries.compactMap { entry -> [Any]? in
        guard case let .MessageEntry(data) = entry else { return nil }
        let id = data.index.messageIndex.id.peerId.toInt64()
        switch mode {
        case "forum":
            let topics = data.topForumTopics.map { hex($0.info.data.data) }
            return [id, data.readState?.state.count as Any, data.forumTopicData.map { hex($0.info.data.data) } as Any, topics]
        case "counters":
            return [id, data.messageCounters[.mention]?.count as Any, data.messageCounters[.reaction]?.count as Any,
                data.messageCounters[.pollVote]?.count as Any]
        default:
            return [id, data.index.pinningIndex as Any]
        }
    }
}

private func folderWatch(_ op: [Any]) -> Disposable {
    let mode = op[2] as! String
    let group = PeerGroupId(rawValue: op[3] as! Int32)
    func record(_ row: Any) { _ = folderSnapshots.modify { $0 + [row] } }
    if mode == "holes" || mode == "items" {
        let key: PostboxViewKey = mode == "holes" ? .allChatListHoles(group) : .additionalChatListItems
        return box.combinedView(keys: [key]).start(next: { view in
            if let holes = view.views[key] as? AllChatListHolesView {
                record(holes.latestHole?.index.timestamp as Any)
            } else {
                record(folderItems((view.views[key] as! AdditionalChatListItemsView).items))
            }
        })
    }
    let filter = folderPredicate(op[4] as! String, op[5] as! [[Int64]])
    let summary = ChatListEntrySummaryComponents(counterKinds: mode == "counters" ? [.mention, .reaction] : [])
    return box.tailChatListView(groupId: group, filterPredicate: filter, count: 20, summaryComponents: summary)
        .start(next: { view, _ in record(folderRows(view, mode)) })
}

func foldersProbe(_ op: [Any]) -> [Any] {
    _ = ProbeFolderItem.register
    switch op[1] as! String {
    case "watch":
        folderSubscription?.dispose()
        barrier()
        _ = folderSnapshots.swap([])
        folderSubscription = folderWatch(op)
    case "stop":
        folderSubscription?.dispose()
        folderSubscription = nil
    case "drain": break
    case "tx":
        return first(box.transaction { tx -> [Any] in
            var reads: [Any] = []
            for raw in op.dropFirst(2) {
                let a = raw as! [Any]
                func peer() -> PeerId { PeerId(a[1] as! Int64) }
                func group() -> PeerGroupId { PeerGroupId(rawValue: a[1] as! Int32) }
                func hole(_ n: Int32) -> ChatListHole {
                    ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(7), namespace: 0, id: n), timestamp: n))
                }
                switch a[0] as! String {
                case "hole": tx.addChatListHole(groupId: group(), hole: hole(a[2] as! Int32))
                case "move":
                    tx.replaceChatListHole(groupId: group(), index: hole(a[2] as! Int32).index, hole: (a[3] as? Int32).map(hole))
                case "holes": reads.append(tx.allChatListHoles(groupId: group()).map { $0.index.timestamp })
                case "replace": tx.replaceAdditionalChatListItems((a[1] as! [[Any]]).map(ProbeFolderItem.init))
                case "items": reads.append(folderItems(tx.getAdditionalChatListItems()))
                case "contacts": tx.replaceContactPeerIds(Set((a[1] as! [Int64]).map(PeerId.init)))
                case "read":
                    let count = a[2] as! Int32
                    tx.resetIncomingReadStates([peer(): [0: .idBased(maxIncomingReadId: 10 - count, maxOutgoingReadId: 0,
                        maxKnownId: 10, count: count, markedUnread: a[3] as! Bool)]])
                case "counter", "member":
                    let kinds: [String: MessageCounterKind] = ["m": .mention, "r": .reaction, "p": .pollVote]
                    let key = MessageCounterKey(peerId: peer(), threadId: nil, kind: kinds[a[2] as! String]!)
                    if a[0] as! String == "counter" {
                        tx.resetMessageCounter(key, holeUpperBound: 3, count: a[3] as! Int32, confirmed: true, answerMessageIds: [])
                    } else {
                        tx.setUnstoredMessageCounterMembership(key, id: a[3] as! Int32, isMember: a[4] as! Bool)
                    }
                case "query":
                    let predicate = folderPredicate(a[2] as! String, a[3] as! [[Int64]])
                    let skip = Set(a[4] as! [Int64])
                    let allowed: (Peer) -> Bool = { !skip.contains($0.id.toInt64()) }
                    let all = tx.getChatListPeers(groupId: group(), filterPredicate: predicate, additionalFilter: allowed)
                    reads.append(all.map { $0.id.toInt64() })
                    for stop in [false, true] {
                        let unread = tx.getUnreadChatListPeerIds(groupId: group(), filterPredicate: predicate,
                            additionalFilter: allowed, stopOnFirstMatch: stop)
                        reads.append(unread.map { $0.toInt64() })
                    }
                default: fatalError("unknown folder action")
                }
            }
            return reads
        })
    default: fatalError("unknown folder operation")
    }
    barrier()
    return folderSnapshots.swap([])
}
