import Foundation
import SwiftSignalKit
@testable import Postbox

private var chatSubscription: Disposable?
private let chatSnapshots = Atomic<[[Any]]>(value: [])
private let chatHidden = Atomic<PeerId?>(value: nil)

private func chatPeer(_ raw: Any) -> PeerId {
    PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value((raw as! NSNumber).int64Value))
}

private func chatPins(_ ids: [PinnedItemId]) -> [Int64] {
    ids.map { item in
        switch item {
        case let .peer(peer): return peer.toInt64()
        }
    }
}

private func chatRow(_ index: ChatListIndex) -> [Int64] {
    let message = index.messageIndex
    return [message.id.peerId.toInt64(), Int64(message.id.id), Int64(message.timestamp), index.pinningIndex.map(Int64.init) ?? -1]
}

func chatsProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "watch":
        chatSubscription?.dispose()
        barrier()
        _ = chatSnapshots.swap([])
        let group = PeerGroupId(rawValue: op[2] as! Int32)
        var predicate: ChatListFilterPredicate?
        if op.count > 3 {
            _ = chatHidden.swap((op[3] as? NSNumber).map(chatPeer))
            predicate = ChatListFilterPredicate(includePeerIds: Set((op[4] as! [Any]).map(chatPeer)),
                excludePeerIds: Set((op[5] as! [Any]).map(chatPeer)), pinnedPeerIds: (op[6] as! [Any]).map(chatPeer),
                messageCounterKind: nil, includeAdditionalPeerGroupIds: (op[7] as! [Int32]).map(PeerGroupId.init(rawValue:)),
                include: { peer, _, _, _, _ in chatHidden.with { $0 != peer.id } })
        }
        chatSubscription = box.tailChatListView(groupId: group, filterPredicate: predicate, count: 30,
            summaryComponents: ChatListEntrySummaryComponents()).start(next: { view, _ in
                let rows = view.entries.map { entry -> Any in
                    switch entry {
                    case let .MessageEntry(data):
                        return chatRow(data.index) + [data.messages.first.map { Int64($0.id.id) } ?? -1]
                    case let .HoleEntry(hole):
                        return ["hole", hole.index.timestamp] as [Any]
                    }
                }
                _ = chatSnapshots.modify { $0 + [rows] }
            })
        barrier()
        return chatSnapshots.swap([])
    case "drain":
        barrier()
        return chatSnapshots.swap([])
    case "stop":
        chatSubscription?.dispose()
        chatSubscription = nil
        barrier()
        return chatSnapshots.swap([])
    case "tx":
        return first(box.transaction { tx -> [Any] in
            var reads: [Any] = []
            for action in op.dropFirst(2) {
                let a = action as! [Any]
                func group() -> PeerGroupId { PeerGroupId(rawValue: a[1] as! Int32) }
                func items() -> [PinnedItemId] { (a[2] as! [Any]).map { .peer(chatPeer($0)) } }
                func messageId() -> MessageId { MessageId(peerId: chatPeer(a[1]), namespace: 0, id: a[2] as! Int32) }
                switch a[0] as! String {
                case "peer":
                    tx.updatePeersInternal([FixturePeer(id: chatPeer(a[1]), title: a[2] as! String)], update: { _, updated in updated })
                case "include":
                    tx.updatePeerChatListInclusion(chatPeer(a[1]), inclusion: .ifHasMessagesOrOneOf(
                        groupId: PeerGroupId(rawValue: a[2] as! Int32), pinningIndex: nil, minTimestamp: a[3] as? Int32))
                case "exclude":
                    tx.updatePeerChatListInclusion(chatPeer(a[1]), inclusion: .notIncluded)
                case "message":
                    let message = StoreMessage(id: messageId(), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: nil, timestamp: a[3] as! Int32, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                        forwardInfo: nil, authorId: nil, text: a[4] as! String, attributes: [], media: [])
                    _ = tx.addMessages([message], location: .Random)
                case "delete":
                    tx.deleteMessages([messageId()], forEachMedia: nil)
                case "allow":
                    _ = chatHidden.swap(nil)
                    tx.updatePeerCachedData(peerIds: [chatPeer(a[1])], update: { _, _ in FixtureCachedPeerData(peerIds: []) })
                case "pin":
                    tx.setPinnedItemIds(groupId: group(), itemIds: items())
                case "pins":
                    reads.append(chatPins(tx.getPinnedItemIds(groupId: group())))
                case "index":
                    if let (g, index) = tx.getPeerChatListIndex(chatPeer(a[1])) {
                        reads.append([Int64(g.rawValue)] + chatRow(index))
                    } else {
                        reads.append(NSNull())
                    }
                case "page":
                    let count = a[2] as! Int
                    let page = tx.getTopChatListIndices(groupId: group(), count: count)
                    let resolved = tx.getTopChatListEntries(groupId: group(), count: count).map { $0.peerId.toInt64() }
                    reads.append([page.indices.map(chatRow), page.holeAmong, resolved] as [Any])
                case "hole", "removeHole":
                    let id = MessageId(peerId: chatPeer(a[2]), namespace: 0, id: a[3] as! Int32)
                    let index = MessageIndex(id: id, timestamp: a[4] as! Int32)
                    if a[0] as! String == "hole" {
                        tx.addChatListHole(groupId: group(), hole: ChatListHole(index: index))
                    } else {
                        tx.replaceChatListHole(groupId: group(), index: index, hole: nil)
                    }
                case "noteFolder":
                    tx.noteChatListFolderChange(chatPeer(a[1]))
                case "notePins":
                    tx.notePinnedItemsServerWrite(groupId: group(), itemIds: items())
                case "marks":
                    reads.append([tx.chatListFolderChangeMark(), tx.pinnedItemsServerWriteMark()])
                case "folderSince":
                    reads.append(tx.chatListFolderChanged(chatPeer(a[1]), since: a[2] as! Int64))
                case "pinsSince":
                    reads.append(tx.pinnedItemsServerWrite(groupId: group(), since: a[2] as! Int64).map { chatPins($0) as Any } ?? NSNull())
                default: fatalError("unknown chat action")
                }
            }
            return reads
        })
    default: fatalError("unknown chat operation")
    }
}
