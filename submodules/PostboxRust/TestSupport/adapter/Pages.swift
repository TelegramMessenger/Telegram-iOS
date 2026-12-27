import Foundation
import SwiftSignalKit
@testable import Postbox

private var pageSubscription: Disposable?
private let pageEvents = Atomic<[Any]>(value: [])
private var pageHidden: [String: (PeerId, Int)] = [:]

private func pageIndex(_ index: ChatListIndex) -> [Int64] {
    let m = index.messageIndex
    return [m.id.peerId.toInt64(), Int64(m.id.id), Int64(m.timestamp), index.pinningIndex.map { Int64($0) } ?? -1]
}

private func pageAnchor(_ value: Any) -> ChatListIndex {
    if value is NSNull { return .absoluteLowerBound }
    if value as? String == "tail" { return .absoluteUpperBound }
    let fields = value as! [Int64]
    let id = MessageId(peerId: PeerId(fields[0]), namespace: 0, id: Int32(fields[1]))
    return ChatListIndex(pinningIndex: UInt16(exactly: fields[3]), messageIndex: MessageIndex(id: id, timestamp: Int32(fields[2])))
}

private func pageSnapshot(_ view: ChatListView, groups: Bool) -> [Any] {
    if groups {
        return view.groupEntries.map { group -> [Any] in
            let peers = group.renderedPeers.map { peer -> [Any] in [peer.peer.peerId.toInt64(), peer.isUnread] }
            return [group.groupId.rawValue, group.message?.text as Any, peers]
        }
    }
    let entries = view.entries.map { entry -> Any in
        switch entry {
        case let .MessageEntry(row): return pageIndex(row.index)
        case let .HoleEntry(hole): return ["hole", hole.index.timestamp] as [Any]
        }
    }
    return [view.earlierIndex.map(pageIndex) as Any, entries, view.laterIndex.map(pageIndex) as Any]
}

private func pageObserve(_ op: [Any]) -> Disposable {
    func emit(_ event: Any) { _ = pageEvents.modify { $0 + [event] } }
    let mode = op[1] as! String
    if mode == "index" || mode == "included" {
        let peer = PeerId(op[2] as! Int64)
        let key: PostboxViewKey = mode == "index" ? .chatListIndex(id: peer) : .peerChatInclusion(peer)
        return box.combinedView(keys: [key]).start(next: { combined in
            if let v = combined.views[key] as? ChatListIndexView {
                let rule: Any
                switch v.inclusion {
                case .notIncluded: rule = NSNull()
                case let .ifHasMessagesOrOneOf(group, pin, floor): rule = [group.rawValue, pin as Any, floor as Any] as [Any]
                }
                emit([rule, v.chatListIndex.map(pageIndex) as Any])
            } else {
                emit((combined.views[key] as! PeerChatInclusionView).inclusion)
            }
        })
    }
    let group = PeerGroupId(rawValue: op[2] as! Int32)
    var filter: ChatListFilterPredicate?
    if op.count > 5 {
        let additional = (op[5] as! [Int32]).map(PeerGroupId.init(rawValue:))
        filter = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: Set((op[6] as! [Int64]).map(PeerId.init)),
            pinnedPeerIds: (op[7] as! [Int64]).map(PeerId.init), messageCounterKind: nil, includeAdditionalPeerGroupIds: additional,
            include: { _, _, _, _, _ in true })
    }
    return box.aroundChatListView(groupId: group, filterPredicate: filter, index: pageAnchor(op[3]),
        count: op[4] as! Int, summaryComponents: .init()).start(next: { view, _ in
            emit(pageSnapshot(view, groups: mode == "groups"))
        })
}

func pagesProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "watch", "groups", "index", "included":
        pageSubscription?.dispose()
        barrier()
        _ = pageEvents.swap([])
        pageSubscription = pageObserve(op)
    case "stop":
        pageSubscription?.dispose()
        pageSubscription = nil
    case "drain": break
    case "tx":
        return first(box.transaction { tx -> [Any] in
            var reads: [Any] = []
            for raw in op.dropFirst(2) {
                let a = raw as! [Any]
                func group() -> PeerGroupId { PeerGroupId(rawValue: a[1] as! Int32) }
                switch a[0] as! String {
                case "seed":
                    let peer = PeerId(a[1] as! Int64)
                    tx.updatePeersInternal([FixturePeer(id: peer, title: "peer-\(peer.toInt64())")]) { _, updated in updated }
                    tx.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: a[4] as! Int32), pinningIndex: nil, minTimestamp: nil))
                    let id = MessageId(peerId: peer, namespace: 0, id: a[2] as! Int32)
                    let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: nil, timestamp: a[3] as! Int32, flags: [], tags: [], globalTags: [], localTags: [],
                        forwardInfo: nil, authorId: nil, text: "m\(id.id)", attributes: [], media: [])
                    _ = tx.addMessages([message], location: .Random)
                case "hide":
                    let peer = PeerId(a[1] as! Int64)
                    pageHidden[a[2] as! String] = (peer, tx.addChatHidden(peerId: peer))
                case "show":
                    let (peer, token) = pageHidden.removeValue(forKey: a[1] as! String)!
                    tx.removeChatHidden(peerId: peer, index: token)
                case "draft":
                    let state = (a[2] as? Int32).map {
                        StoredPeerChatInterfaceState(overrideChatTimestamp: $0, historyScrollMessageIndex: nil,
                            associatedMessageIds: [], data: Data([1]))
                    }
                    tx.setPeerChatInterfaceState(PeerId(a[1] as! Int64), state: state)
                case "clear":
                    tx.removeAllChatListEntries(groupId: group(), exceptPeerNamespace: ._internalFromInt32Value(a[2] as! Int32))
                case "namespace":
                    let entries = tx.getChatListNamespaceEntries(groupId: group(), namespace: a[2] as! Int32, summaryTag: nil)
                    reads.append(entries.map { entry -> Any in
                        switch entry {
                        case .peer: return pageIndex(entry.index)
                        case let .hole(index): return ["hole", index.timestamp] as [Any]
                        }
                    })
                case "unread":
                    let anchor = (a[2] as? Int64).flatMap { tx.getPeerChatListIndex(PeerId($0))?.1 }
                    let positions: [ChatListRelativePosition] = [.earlier(than: anchor), .later(than: anchor)]
                    reads.append(positions.map { position in
                        tx.getRelativeUnreadChatListIndex(filtered: a[3] as! Bool, position: position, groupId: group())?.messageIndex.id.peerId.toInt64() as Any
                    })
                default: fatalError("unknown pages action")
                }
            }
            return reads
        })
    default: fatalError("unknown pages operation")
    }
    barrier()
    return pageEvents.swap([])
}
