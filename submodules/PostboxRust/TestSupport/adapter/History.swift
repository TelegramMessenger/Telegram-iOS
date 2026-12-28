import Foundation
import Postbox
import SwiftSignalKit

private func historySnapshot(_ view: MessageHistoryView, includeNamespace: Bool = false) -> [Any] {
    func index(_ value: MessageIndex?) -> Any {
        guard let value else { return NSNull() }
        return includeNamespace ? [value.id.namespace, value.id.id, value.timestamp] : [value.id.id, value.timestamp]
    }
    let anchor: Any
    switch view.anchorIndex {
    case .upperBound: anchor = "upper"
    case .lowerBound: anchor = "lower"
    case let .message(value): anchor = index(value)
    }
    return [anchor, view.entries.map { index($0.index) }, index(view.earlierId), index(view.laterId),
            view.holeEarlier, view.holeLater, view.isLoading, view.isLoadingEarlier, view.isAnchorOnlyWhileLoading]
}

func historyProbe(_ op: [Any]) -> [Any] {
    let peer = PeerId(namespace: ._internalFromInt32Value((op[1] as! NSNumber).int32Value), id: ._internalFromInt64Value(7001))
    func id(_ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
    func change(_ action: [Any]) {
        first(box.transaction { tx -> Void in
            switch action[0] as! String {
            case "insert":
                let messages = (action[1] as! [[Int32]]).map { pair in
                    StoreMessage(id: MessageId(peerId: peer, namespace: pair.count > 2 ? pair[2] : 0, id: pair[0]),
                                 customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                                 threadId: nil, timestamp: pair[1], flags: [], tags: [], globalTags: [], localTags: [],
                                 forwardInfo: nil, authorId: nil, text: String(pair[0]), attributes: [], media: [])
                }
                _ = tx.addMessages(messages, location: .Random)
            case "delete":
                tx.deleteMessages((action[1] as! [Int32]).map(id), forEachMedia: nil)
            case "hole", "close":
                let range = (action[1] as! Int32)...(action[2] as! Int32)
                if action[0] as! String == "hole" {
                    tx.addHole(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: range)
                } else {
                    tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: range)
                }
            default: fatalError("unknown history change")
            }
        })
    }
    let location = ChatLocationInput.peer(peerId: peer, threadId: nil)
    switch op[2] as! String {
    case "view":
        let anchor: HistoryViewInputAnchor
        if let pair = op[3] as? [Int32] {
            anchor = .index(MessageIndex(id: id(pair[0]), timestamp: pair[1]))
        } else if let n = op[3] as? Int32 {
            anchor = .message(id(n))
        } else {
            anchor = op[3] as! String == "upper" ? .upperBound : .lowerBound
        }
        let ignored = Set((op[6] as! [Int32]).map(id)), range = op[7] as! [Int32]
        let spaces = op.count > 8 ? op[8] as! [Int32] : [0]
        return first(box.transaction { tx in
            historySnapshot(tx.getMessagesHistoryViewState(input: .single(peerId: peer, threadId: nil),
                ignoreMessagesInTimestampRange: range.isEmpty ? nil : range[0]...range[1],
                ignoreMessageIds: ignored, count: op[4] as! Int, clipHoles: op[5] as! Bool,
                anchor: anchor, namespaces: .just(Set(spaces))), includeNamespace: op.count > 8)
        })
    case "watch":
        let signal: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>
        if let n = op[3] as? Int32 {
            signal = box.aroundIdMessageHistoryViewForLocation(location, ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: [], count: op[4] as! Int, messageId: id(n), topTaggedMessageIdNamespaces: [],
                tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .just([0]), orderStatistics: [],
                includeAnchorWhileLoading: true)
        } else {
            signal = box.aroundMessageHistoryViewForLocation(location, anchor: .upperBound,
                ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: op[4] as! Int,
                fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil,
                appendMessagesFromTheSameGroup: false, namespaces: .just([0]), orderStatistics: [])
        }
        let updates = Atomic<[[Any]]>(value: []), ready = DispatchSemaphore(value: 0)
        let subscription = signal.start(next: { view, type, _ in
            let row: [Any] = [String(describing: type), historySnapshot(view)]
            _ = updates.modify { $0 + [row] }
            ready.signal()
        })
        defer { subscription.dispose() }
        guard ready.wait(timeout: .now() + 15) == .success else { fatalError("history subscription timeout") }
        var batches: [Any] = [updates.swap([])]
        for item in op.dropFirst(5) {
            change(item as! [Any])
            barrier()
            batches.append(updates.swap([]))
        }
        return batches
    default:
        change(Array(op.dropFirst(2)))
        return []
    }
}
