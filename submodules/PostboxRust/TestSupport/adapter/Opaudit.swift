import Foundation
import Postbox
import SwiftSignalKit

private func opauditCopy() -> [Any] {
    let root = directory + "/opaudit-copy"
    let source = root + "/original"
    let temp = root + "/temp/copy/temp-1"
    let fs = FileManager.default
    try! fs.createDirectory(atPath: source + "/db", withIntermediateDirectories: true, attributes: nil)
    try! fs.createDirectory(atPath: temp, withIntermediateDirectories: true, attributes: nil)
    try! bytes("a1").write(to: URL(fileURLWithPath: source + "/db/row"))
    try! bytes("b2").write(to: URL(fileURLWithPath: temp + "/0"))
    TempBox.initializeShared(basePath: root, processType: "copy", launchSpecificId: 1)
    let outcome = first(openPostbox(basePath: source, seedConfiguration: seed,
        encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: false,
        isTemporary: true, isReadOnly: true, useCopy: true, useCaches: false, removeDatabaseOnError: false))
    let status: String
    switch outcome {
    case .error: status = "error"
    case .upgrading: status = "upgrading"
    case .postbox: status = "open"
    }
    return [status, hex(fs.contents(atPath: source + "/db/row")!), hex(fs.contents(atPath: temp + "/0")!)]
}

private func opauditTx(_ actions: ArraySlice<Any>) -> [Any] {
    first(box.transaction { tx -> [Any] in
        var reads: [Any] = []
        for item in actions {
            let a = item as! [Any]
            func n(_ i: Int) -> NSNumber { a[i] as! NSNumber }
            func peer(_ i: Int) -> PeerId { PeerId(n(i).int64Value) }
            func id(_ peer: PeerId, _ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
            func index(_ i: Int, _ j: Int, _ k: Int) -> MessageIndex {
                MessageIndex(id: id(peer(i), n(j).int32Value), timestamp: n(k).int32Value)
            }
            func message(_ id: MessageId, _ timestamp: Int32, _ thread: Int64?) -> StoreMessage {
                StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread,
                    timestamp: timestamp, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                    authorId: nil, text: "operation fixture", attributes: [], media: [])
            }
            switch a[0] as! String {
            case "close":
                tx.closeHistoryRange(peerId: peer(1), threadId: nil, namespace: 0, space: .everywhere, range: 1 ... (Int32.max - 1))
            case "holes":
                tx.addHole(peerId: peer(1), threadId: nil, namespace: 0, space: .everywhere, range: 1 ... 3)
            case "read-holes":
                reads.append(Array(tx.getHoles(peerId: peer(1), threadId: nil, namespace: 0, space: .everywhere, in: 1 ... 3)))
            case "mark-start":
                tx.markHistoryStart(peerId: peer(1), namespace: 0, threadId: nil, id: n(2).int32Value)
            case "anchor":
                tx.setMessageHistoryAnchor(peerId: peer(1), namespace: 0, anchor: .id(n(2).int32Value))
                tx.storeSentMessageInPlace(id(peer(1), n(2).int32Value), sequenced: false)
                reads.append(tx.getMessageHistoryAnchor(peerId: peer(1), namespace: 0) == nil)
            case "put":
                let index = index(1, 2, 3)
                _ = tx.addMessages([message(index.id, index.timestamp, (a[4] as? NSNumber)?.int64Value)], location: .Random)
            case "global-fill":
                let fixture = index(1, 2, 3)
                let old = n(4).boolValue ? MessageIndex.absoluteUpperBound() : MessageIndex(id: id(peer(1), 99), timestamp: 999)
                tx.replaceGlobalMessageTagsHole(globalTags: GlobalMessageTags(rawValue: 1), index: old, with: nil,
                    messages: [message(fixture.id, fixture.timestamp, 8)])
                reads.append(tx.messageExists(id: fixture.id))
            case "counter-reset":
                let key = MessageCounterKey(peerId: peer(1), threadId: 7, kind: .reaction)
                tx.resetMessageCounter(key, holeUpperBound: 10, count: 5, confirmed: true, answerMessageIds: [7, 88])
                let stats = tx.getMessageCounterStats(key)!
                reads.append([stats.count, stats.knownMembers])
            case "peer":
                let pid = peer(1)
                tx.updatePeersInternal([FixturePeer(id: pid, title: String(pid.toInt64()))]) { _, new in new }
            case "include":
                tx.updatePeerChatListInclusion(peer(1), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            case "related":
                let old = id(peer(2), n(3).int32Value)
                tx.updatePeerCachedData(peerIds: [peer(1)]) { _, _ in
                    FixtureCachedPeerData(peerIds: [], associatedHistoryMessageId: old)
                }
            case "read":
                let item = index(1, 2, 3)
                let count = n(4).int32Value
                let state: PeerReadState = n(5).boolValue
                    ? .indexBased(maxIncomingReadIndex: item, maxOutgoingReadIndex: item, count: count, markedUnread: false)
                    : .idBased(maxIncomingReadId: item.id.id, maxOutgoingReadId: item.id.id, maxKnownId: item.id.id, count: count, markedUnread: false)
                tx.resetIncomingReadStates([item.id.peerId: [0: state]])
            case "scroll":
                let item = index(1, 2, 3)
                tx.setPeerChatInterfaceState(item.id.peerId, state: StoredPeerChatInterfaceState(
                    overrideChatTimestamp: nil, historyScrollMessageIndex: item, associatedMessageIds: [], data: nil))
            case "story-top":
                tx.setStoryItemsInexactMaxId(peerId: peer(1), id: n(2).int32Value, hasLiveItems: true)
            case "story-stats":
                reads.append(tx.getPeerStoryStats(peerId: peer(1)).map {
                    [$0.totalCount, $0.unseenCount, $0.hasLiveItems] as [Any]
                } as Any)
            default:
                fatalError("unknown audit transaction")
            }
        }
        return reads
    })
}

func opauditProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "copy": return opauditCopy()
    case "tx": return opauditTx(op.dropFirst(2))
    case "history": return [postgapsProbe(["postgaps", "history", op[2], NSNull(), false])[0]]
    case "pending": return postgapsProbe(["postgaps", "tx"] + Array(op.dropFirst(2)))
    default: fatalError("unknown audit request")
    }
}
