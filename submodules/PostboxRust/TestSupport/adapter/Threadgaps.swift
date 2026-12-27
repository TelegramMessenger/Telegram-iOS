import Foundation
import SwiftSignalKit
@testable import Postbox

private let gapPeer = PeerId(9500)

private func gapEquality(_ m: Message, _ field: String) -> [Bool] {
    func forum(_ f: String) -> MessageHistoryThreadIndexItem {
        MessageHistoryThreadIndexItem(id: f == "id" ? 12 : 11, pinnedIndex: f == "pin" ? 0 : nil,
            index: f == "index" ? m.index.peerLocalSuccessor() : m.index,
            info: CodableEntry(data: Data([f == "data" ? 1 : 0])),
            messageCounters: f == "stats" ? [.mention: .init(count: 2, knownMembers: 0, lowest: nil, confirmed: false)] : [:],
            topMessage: top(f), embeddedInterfaceState: draft(f))
    }
    func saved(_ f: String) -> EngineMessageHistorySavedMessagesThread.Item {
        .init(id: f == "id" ? 12 : 11, peer: FixturePeer(id: PeerId(11), title: f == "peer" ? "new" : "old"),
            pinnedIndex: f == "pin" ? 0 : nil, index: f == "index" ? m.index.peerLocalSuccessor() : m.index,
            topMessage: top(f), unreadCount: f == "unread" ? 1 : 0, markedUnread: f == "marked",
            embeddedInterfaceState: draft(f))
    }
    func top(_ f: String) -> Message? {
        switch f {
        case "missing": return nil
        case "date": return m.withUpdatedTimestamp(m.timestamp + 1)
        case "version": return m.withUpdatedStableVersion(stableVersion: m.stableVersion + 1)
        case "text": return m.withUpdatedText("changed")
        default: return m
        }
    }
    func draft(_ f: String) -> StoredPeerChatInterfaceState? {
        f == "draft" ? .init(overrideChatTimestamp: 100, historyScrollMessageIndex: nil, associatedMessageIds: [], data: Data([1])) : nil
    }
    return [forum("") == forum(field), saved("") == saved(field)]
}

private func gapTables(_ tx: Transaction, _ a: [Any]) -> Any? {
    let db = tx.postboxImpl!
    let table = db.messageHistoryThreadsTable
    let tags = db.messageHistoryThreadTagsTable
    let metadata = db.messageHistoryMetadataTable
    let tag = MessageTags(rawValue: 2)
    let action = a[0] as! String
    func n(_ i: Int) -> Int32 { (a[i] as! NSNumber).int32Value }
    func thread() -> Int64 { (a[1] as! NSNumber).int64Value }
    func id(_ value: Int32, _ ns: Int32 = 0) -> MessageId { MessageId(peerId: gapPeer, namespace: ns, id: value) }
    func index(_ i: Int) -> MessageIndex? {
        guard let fields = a[i] as? [NSNumber] else { return nil }
        return MessageIndex(id: id(fields[0].int32Value), timestamp: fields[1].int32Value)
    }
    switch action {
    case "put":
        let message = StoreMessage(id: id(n(2), n(3)), customStableId: nil, globallyUniqueId: nil,
            groupingKey: nil, threadId: thread(), timestamp: n(4), flags: [], tags: MessageTags(rawValue: UInt32(n(5))),
            globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "row", attributes: [], media: [])
        _ = tx.addMessages([message], location: .Random)
    case "sides":
        let from = index(2)
        let include = a[3] as! Bool
        let limit = Int(n(4))
        let previous = table.earlierIndices(threadId: thread(), peerId: gapPeer, namespace: 0, index: from, includeFrom: include, count: limit)
        let next = table.laterIndices(threadId: thread(), peerId: gapPeer, namespace: 0, index: from, includeFrom: include, count: limit)
        let priorTagged = tags.earlierIndices(tag: tag, threadId: thread(), peerId: gapPeer, namespace: 0, index: from, includeFrom: include, minIndex: index(5), count: limit)
        let nextTagged = tags.laterIndices(tag: tag, threadId: thread(), peerId: gapPeer, namespace: 0, index: from, includeFrom: include, count: limit)
        return [previous, next, priorTagged, nextTagged].map { $0.map { $0.id.id } }
    case "ranges":
        let range = n(2)...n(3)
        let reverse = a[6] as! Bool
        let limit = Int(n(7))
        let all = table.indices(threadId: thread(), peerId: gapPeer, namespace: 0, idRange: range, after: index(4), before: index(5), fromUpper: reverse, limit: limit)
        let tagged = tags.indices(tag: tag, threadId: thread(), peerId: gapPeer, namespace: 0, idRange: range, after: index(4), before: index(5), fromUpper: reverse, limit: limit)
        return [all, tagged].map { $0.map { $0.id.id } }
    case "location":
        return tags.entryLocation(at: index(2)!, threadId: thread(), tag: tag).map { [$0.index, $0.count] } as Any
    case "overview":
        let count = table.getMessageCountInRange(threadId: thread(), peerId: gapPeer, namespace: 0, lowerBound: nil, upperBound: nil)
        let top = table.getTop(peerId: gapPeer, threadId: thread(), namespaces: [0, 1])
        return [count, top?.id.namespace as Any, top?.id.id as Any, tags.debugGetAllIndices().map { $0.id.id }.sorted()] as [Any]
    case "random":
        let ignored = (a[2] as! [Int32]).map { id($0) }
        let allowed = Set(a[3] as! [Int32])
        return tags.findRandomIndex(peerId: gapPeer, threadId: thread(), namespace: 0, tag: tag,
            ignoreIds: (ignored, Set(ignored)), isMessage: { allowed.contains($0.id.id) })?.id.id as Any
    case "hole":
        tx.addHole(peerId: gapPeer, threadId: thread(), namespace: 0, space: .everywhere, range: n(2)...n(3))
    case "floor":
        return tx.holeLowerBoundForTopValidRange(peerId: gapPeer, threadId: thread(), namespace: 0, space: .everywhere)
    case "flags":
        return [metadata.isGroupFeedIndexInitialized(.group(n(1))), metadata.isPeerTagInitialized(peerId: gapPeer, tag: tag),
            metadata.isPeerCustomTagInitialized(peerId: gapPeer, threadId: thread(), tag: n(2))]
    case "initialize":
        metadata.setGroupFeedIndexInitialized(.group(n(1)))
        metadata.setPeerTagInitialized(peerId: gapPeer, tag: tag)
        metadata.setPeerCustomTagInitialized(peerId: gapPeer, threadId: thread(), tag: n(2))
    case "removeCustom": metadata.removePeerCustomTagInitializedList()
    case "next": return metadata.getNextMessageIdAndIncrement(PeerId(thread()), namespace: n(2)).id
    case "operation": return metadata.getNextPeerOperationLogIndex()
    case "total":
        let group = PeerGroupId.group(n(1))
        if a.count > 2 {
            let counters = ChatListTotalUnreadCounters(messageCount: n(2), chatCount: n(3))
            metadata.setTotalUnreadState(groupId: group, state: .init(absoluteCounters: [.init(rawValue: 1): counters], filteredCounters: [:]))
        }
        let result = metadata.getTotalUnreadState(groupId: group).absoluteCounters[.init(rawValue: 1)]
        return [result?.messageCount as Any, result?.chatCount as Any] as [Any]
    case "flush": metadata.clearMemoryCache()
    case "compare":
        let m = tx.getMessage(id(n(1)))!
        return (a[2] as! [String]).map { gapEquality(m, $0) }
    case "refresh":
        let forum = MutableMessageHistoryThreadIndexView(postbox: db, peerId: gapPeer, summaryComponents: .init())
        let saved = MutableMessageHistorySavedMessagesIndexView(postbox: db, peerId: gapPeer)
        let info = MutableMessageHistoryThreadInfoView(postbox: db, peerId: gapPeer, threadId: thread())
        let changes = [forum.refreshDueToExternalTransaction(postbox: db), saved.refreshDueToExternalTransaction(postbox: db), info.refreshDueToExternalTransaction(postbox: db)]
        let topics = (forum.immutableView() as! MessageHistoryThreadIndexView).items
        let sources = (saved.immutableView() as! MessageHistorySavedMessagesIndexView).items
        let detail = (info.immutableView() as! MessageHistoryThreadInfoView).info
        return [changes, forum.topHole()?.index?.messageId as Any, saved.topHole()?.index?.messageId as Any,
            topics.map { $0.id }, sources.map { $0.id }, detail?.summary.totalUnreadCount as Any] as [Any]
    default: fatalError("unknown thread table action")
    }
    return nil
}

func threadgapsProbe(_ op: [Any]) -> [Any] {
    if op[1] as? String == "info" {
        let key = PostboxViewKey.messageHistoryThreadInfo(peerId: gapPeer, threadId: op[2] as! Int64)
        let samples = Atomic<[Any]>(value: [])
        let subscription = box.combinedView(keys: [key]).start(next: { view in
            let info = (view.views[key] as! MessageHistoryThreadInfoView).info
            let value = info.map { [hex($0.data.data), $0.summary.totalUnreadCount, $0.summary.isMarkedUnread] as [Any] }
            _ = samples.modify { $0 + [value as Any] }
        })
        defer { subscription.dispose() }
        barrier()
        var result: [Any] = [samples.swap([])]
        for actions in op.dropFirst(3) {
            _ = threadsProbe(["threads", Int32(0), "tx"] + (actions as! [Any]))
            barrier()
            result.append(samples.swap([]))
        }
        return result
    }
    return first(box.transaction { tx in op.dropFirst().compactMap { gapTables(tx, $0 as! [Any]) } })
}
