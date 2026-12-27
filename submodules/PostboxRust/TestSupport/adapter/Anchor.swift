import Foundation
import SwiftSignalKit
@testable import Postbox

private func anchorComparison(_ values: [Any]) -> [Any] {
    let anchors = values.map { item -> MessageHistoryAnchorIndex in
        if let value = item as? String { return value == "lo" ? .lowerBound : .upperBound }
        let fields = item as! [Int32]
        let id = MessageId(peerId: PeerId(Int64(fields[0])), namespace: fields[1], id: fields[2])
        return .message(MessageIndex(id: id, timestamp: fields[3]))
    }
    return anchors.map { lhs in
        anchors.map { rhs -> [Bool] in
            var result = [lhs < rhs, lhs == rhs]
            if case let .message(index) = rhs {
                result.append(lhs.isLess(than: index))
                result.append(lhs.isLessOrEqual(to: index))
            }
            return result
        }
    }
}

private func anchorObservation(_ view: MessageHistoryView) -> [Any] {
    let position: Any
    switch view.anchorIndex {
    case .upperBound: position = "hi"
    case .lowerBound: position = "lo"
    case let .message(index): position = index.id.id
    }
    let partial = view.anchorOnlyWhileLoading().map { v -> [Any] in
        [v.entries.map { $0.message.id.id }, v.isAnchorOnlyWhileLoading, v.isLoading,
         v.holeEarlier, v.holeLater, v.maxReadIndex?.id.id as Any]
    }
    return [position, view.entries.map { $0.message.id.id }, view.earlierId?.id.id as Any,
        view.laterId?.id.id as Any, view.holeEarlier, view.holeLater, view.isLoading,
        view.maxReadIndex?.id.id as Any, partial as Any]
}

func anchorProbe(_ op: [Any]) -> [Any] {
    let mode = op[1] as! String
    if mode == "compare" { return anchorComparison(op[2] as! [Any]) }
    let config = op[2] as! [String: Any]
    let peer = PeerId(namespace: ._internalFromInt32Value(config["namespace"] as? Int32 ?? 0),
                      id: ._internalFromInt64Value(71))
    func id(_ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
    func index(_ n: Int32) -> MessageIndex { MessageIndex(id: id(n), timestamp: 100 + n) }
    func change(_ actions: [[Any]]) {
        first(box.transaction { tx -> Void in
            for a in actions {
                let name = a[0] as! String
                switch name {
                case "include":
                    let peers = (a[1] as! [Int64]).map { FixturePeer(id: PeerId($0), title: "peer-\($0)") }
                    tx.updatePeersInternal(peers) { _, value in value }
                    for p in peers {
                        tx.updatePeerChatListInclusion(p.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root,
                            pinningIndex: nil, minTimestamp: nil))
                    }
                case "put", "edit":
                    let owner = (a[1] as? Int64).map { PeerId($0) } ?? peer
                    let threadId = a[2] as? Int64
                    let messages = a.dropFirst(3).map { raw -> StoreMessage in
                        let fields = raw as! [Any]
                        let n = fields[0] as! Int32
                        let flags: StoreMessageFlags = fields[2] as! Bool ? [.Incoming,.TopIndexable] : [.Incoming]
                        return StoreMessage(id: MessageId(peerId: owner, namespace: 0, id: n), customStableId: nil,
                            globallyUniqueId: nil, groupingKey: fields[1] as? Int64, threadId: threadId,
                            timestamp: index(n).timestamp, flags: flags, tags: [], globalTags: [], localTags: [],
                            forwardInfo: nil, authorId: nil, text: fields[3] as! String, attributes: [], media: [])
                    }
                    if name == "put" {
                        _ = tx.addMessages(messages, location: .Random)
                    } else {
                        for message in messages {
                            if case let .Id(key) = message.id { tx.updateMessage(key) { _ in .update(message) } }
                        }
                    }
                case "delete":
                    let owner = (a[1] as? Int64).map { PeerId($0) } ?? peer
                    let ids = (a[2] as! [Int32]).map { MessageId(peerId: owner, namespace: 0, id: $0) }
                    tx.deleteMessages(ids, forEachMedia: nil)
                case "hole", "close":
                    let thread = a[1] as? Int64
                    let range = (a[2] as! Int32)...(a[3] as! Int32)
                    if name == "hole" {
                        tx.addHole(peerId: peer, threadId: thread, namespace: 0, space: .everywhere, range: range)
                    } else {
                        tx.closeHistoryRange(peerId: peer, threadId: thread, namespace: 0, space: .everywhere, range: range)
                    }
                case "info":
                    let info = StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()),
                        summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
                    tx.setMessageHistoryThreadInfo(peerId: peer, threadId: a[1] as! Int64, info: a[2] as! Bool ? info : nil)
                case "boundary":
                    let state = (a[1] as? Int32).map {
                        StoredPeerThreadCombinedState(data: CodableEntry(data: Data()),
                            validIndexBoundary: .init(timestamp: 0, threadId: 5, messageId: $0))
                    }
                    tx.setPeerThreadCombinedState(peerId: peer, state: state)
                default: fatalError("unknown anchor change")
                }
            }
        })
    }
    if mode == "danglingTop" {
        let row = first(box.transaction { tx in tx.postboxImpl!.messageHistoryTable.getMessage(index(4))! })
        change([["delete", NSNull(), [Int32(4)]]])
        return first(box.transaction { tx -> [Any] in
            let db = tx.postboxImpl!
            db.peerChatTopTaggedMessageIdsTable.replay(historyOperationsByPeerId: [peer: [.InsertMessage(row)]])
            return [db.peerChatTopTaggedMessageIdsTable.get(peerId: peer, threadId: nil, namespace: 0)?.id as Any, tx.getMessage(id(4)) == nil]
        })
    }
    if mode == "tx" {
        change(op.dropFirst(3).map { $0 as! [Any] })
        return []
    }
    func external(_ spec: [String: Any]) -> MessageHistoryViewExternalInput {
        var holes = IndexSet()
        for pair in spec["holes"] as? [[Int]] ?? [] {
            holes.insert(integersIn: pair[0]...pair[1])
        }
        let content: MessageHistoryViewExternalInput.Content
        if let ids = spec["messages"] as? [Int32] {
            content = .messages(indices: ids.map(index), holes: [0: holes], userId: 71)
        } else {
            content = .thread(peerId: peer, id: 5, holes: [0: holes])
        }
        return MessageHistoryViewExternalInput(content: content,
            maxReadIncomingMessageId: (spec["read"] as? Int32).map(id), maxReadOutgoingMessageId: nil)
    }
    let count = config["count"] as? Int ?? 20
    let ignored = Set((config["ignore"] as? [Int32] ?? []).map(id))
    let anchor: HistoryViewInputAnchor
    if let n = config["at"] as? Int32 { anchor = .index(index(n)) }
    else if config["at"] as? String == "lo" { anchor = .lowerBound }
    else { anchor = .upperBound }
    if mode == "messages" {
        let input = MessageHistoryViewInput.external(external(config))
        let skip = (config["skip"] as? [Int32]).map { index($0[0]).timestamp...index($0[1]).timestamp }
        return first(box.transaction { tx in
            anchorObservation(tx.getMessagesHistoryViewState(input: input, ignoreMessagesInTimestampRange: skip,
                ignoreMessageIds: ignored, count: count, clipHoles: true, anchor: anchor, namespaces: .just([0])))
        })
    }
    let updates = ValuePromise<MessageHistoryViewExternalInput>()
    let signal: Signal<[Any], NoError>
    switch mode {
    case "top", "stats", "combined":
        let key: PostboxViewKey
        if mode == "top" {
            key = .topChatMessage(peerIds: (config["peers"] as! [Int64]).map { PeerId($0) })
        } else if mode == "stats" {
            key = .savedMessagesStats(peerId: peer)
        } else {
            key = .historyView(.init(peerId: peer, threadId: config["thread"] as? Int64,
                clipHoles: true, trackHoles: false, ignoreMessageIds: ignored, anchor: anchor,
                appendMessagesFromTheSameGroup: false, namespaces: .all, count: count))
        }
        signal = box.combinedView(keys: [key]) |> map { combined -> [Any] in
            let view = combined.views[key]!
            if let top = view as? TopChatMessageView {
                return top.messages.keys.sorted().map { owner -> [Any] in
                    let message = top.messages[owner]!
                    return [owner.toInt64(), message.id.id, message.text]
                }
            }
            if let stats = view as? MessageHistorySavedMessagesStatsView { return [stats.isLoading, stats.count] }
            return anchorObservation(view as! MessageHistoryView)
        }
    case "interest", "thread", "threadId":
        updates.set(external(config))
        let location = ChatLocationInput.thread(peerId: peer, threadId: 5, data: updates.get())
        let history: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>
        if mode == "interest" {
            history = box.aroundMessageOfInterestHistoryViewForChatLocation(location,
                ignoreMessagesInTimestampRange: nil, ignoreMessageIds: ignored, count: count,
                topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false,
                namespaces: .all, orderStatistics: [], customUnreadMessageId: nil,
                additionalData: [], useRootInterfaceStateForThread: false)
        } else if mode == "threadId" {
            history = box.aroundIdMessageHistoryViewForLocation(location, ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: ignored, count: count, messageId: id(config["at"] as! Int32),
                topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false,
                namespaces: .all, orderStatistics: [])
        } else {
            history = box.aroundMessageHistoryViewForLocation(location, anchor: anchor,
                ignoreMessagesInTimestampRange: nil, ignoreMessageIds: ignored, count: count,
                fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil,
                appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [])
        }
        signal = history |> map { view, type, _ in [String(describing: type), anchorObservation(view)] as [Any] }
    case "tagged":
        let location = ChatLocationInput.peer(peerId: peer, threadId: config["thread"] as? Int64)
        signal = box.aroundMessageHistoryViewForLocation(location, anchor: anchor,
            ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: count,
            fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [0], tag: nil,
            appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [])
        |> map { view, _, _ in
            [view.entries.map { $0.message.id.id }, view.topTaggedMessages.map { $0.id.id }] as [Any]
        }
    default: fatalError("unknown anchor mode")
    }
    let ready = DispatchSemaphore(value: 0)
    let batches = Atomic<[[Any]]>(value: [])
    let subscription = signal.start(next: { value in
        _ = batches.modify { $0 + [value] }
        ready.signal()
    })
    defer { subscription.dispose() }
    func awaitView() {
        guard ready.wait(timeout: .now() + 15) == .success else { fatalError("anchor subscription timeout") }
    }
    awaitView()
    var reads: [Any] = [batches.swap([])]
    for batch in op.dropFirst(3) {
        if let next = batch as? [String: Any] {
            while ready.wait(timeout: .now()) == .success {}
            updates.set(external(next))
            awaitView()
        } else {
            change(batch as! [[Any]])
        }
        barrier()
        reads.append(batches.swap([]))
    }
    return reads
}
