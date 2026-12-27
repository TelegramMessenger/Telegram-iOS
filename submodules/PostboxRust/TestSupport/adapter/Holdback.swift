import Foundation
import SwiftSignalKit
@testable import Postbox

private final class HoldbackReply: MessageAttribute {
    static let register: Void = declareEncodable(HoldbackReply.self, f: HoldbackReply.init(decoder:))
    let target: MessageId
    var associatedMessageIds: [MessageId] { [target] }
    init(_ target: MessageId) { self.target = target }
    init(decoder: PostboxDecoder) {
        target = MessageId(peerId: PeerId(decoder.decodeInt64ForKey("p", orElse: 0)), namespace: 0,
                           id: decoder.decodeInt32ForKey("i", orElse: 0))
    }
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(target.peerId.toInt64(), forKey: "p")
        encoder.encodeInt32(target.id, forKey: "i")
    }
}

private func holdbackProjection(_ view: MessageHistoryView, _ peer: PeerId, _ reads: [[Int32]]) -> [Any] {
    func fixed(_ pair: [Int32]) -> MessageHistoryViewReadState? {
        if pair.isEmpty { return nil }
        let state = PeerReadState.idBased(maxIncomingReadId: pair[0], maxOutgoingReadId: 0,
                                          maxKnownId: 100, count: pair[1], markedUnread: false)
        return .peer([peer: CombinedPeerReadState(states: [(0,state)])])
    }
    func inspect(_ base: MessageHistoryView) -> [Any] {
        let boundaries = reads.map { pair -> Any in
            let adjusted = MessageHistoryView(base: base, fixed: fixed(pair), transient: nil)
            return adjusted.maxReadIndex.map { [$0.id.id, $0.timestamp] } as Any
        }
        return [base.entries.map { $0.message.id.id }, base.entries.map { $0.location?.index as Any },
                base.isAnchorOnlyWhileLoading, base.earlierId?.id.id as Any, base.laterId?.id.id as Any, boundaries]
    }
    return [inspect(view), view.anchorOnlyWhileLoading().map(inspect) as Any]
}

private func holdbackSearch(_ entries: [MessageHistoryEntry], _ peer: PeerId, _ queries: [Any]) -> [Any] {
    let rendered = entries.map { MessageHistoryMessageEntry(message: $0.message, location: $0.location,
        monthLocation: $0.monthLocation, attributes: $0.attributes) }
    let mutable = rendered.map { MutableMessageHistoryEntry.MessageEntry($0, reloadAssociatedMessages: false, reloadPeers: false) }
    return queries.map { query -> [Any] in
        let anchor: HistoryViewAnchor
        if let n = query as? Int32 {
            anchor = .index(MessageIndex(id: MessageId(peerId: peer, namespace: 0, id: n), timestamp: n * 10))
        } else {
            anchor = query as! String == "lo" ? .lowerBound : .upperBound
        }
        return [binaryIndexOrLower(entries, anchor, peerId: peer, namespace: 0),
                binaryIndexOrLower(entries, anchor), binaryIndexOrLower(rendered, anchor, peerId: peer, namespace: 0),
                binaryIndexOrLower(rendered, anchor), binaryIndexOrLower(mutable, anchor),
                entries.map { anchor.isEqualOrLower(than: $0.index, peerId: peer, namespace: 0) }]
    }
}

func holdbackProbe(_ op: [Any]) -> [Any] {
    _ = HoldbackReply.register
    let mode = op[1] as! String
    let config = op[2] as! [String: Any]
    let peer = PeerId(namespace: ._internalFromInt32Value(mode == "gap" ? 3 : 0), id: ._internalFromInt64Value(909))
    let author = PeerId(910)
    func id(_ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
    func apply(_ batch: [[Any]]) {
        first(box.transaction { tx -> Void in
            for a in batch {
                let name = a[0] as! String
                switch name {
                case "peers":
                    tx.updatePeersInternal([FixturePeer(id: peer, title: "chat"), FixturePeer(id: author, title: "sender")]) { _, new in new }
                case "put":
                    let options = a[2] as! [String:Any]
                    let messages = (a[1] as! [Int32]).map { n -> StoreMessage in
                        var attributes: [MessageAttribute] = []
                        if let target = options["reply"] as? Int32 { attributes.append(HoldbackReply(id(target))) }
                        if let custom = options["custom"] as? String { attributes.append(FixtureTag(custom)) }
                        let flags: StoreMessageFlags
                        if options["pending"] as? Bool == true { flags = [.Unsent] }
                        else if options["out"] as? Bool == true { flags = [] }
                        else { flags = [.Incoming] }
                        return StoreMessage(id: id(n), customStableId: nil, globallyUniqueId: nil,
                            groupingKey: options["group"] as? Int64, threadId: options["thread"] as? Int64,
                            timestamp: n * 10, flags: flags, tags: MessageTags(rawValue: options["tag"] as? UInt32 ?? 0),
                            globalTags: [], localTags: [], forwardInfo: nil, authorId: author,
                            text: options["text"] as? String ?? "m\(n)", attributes: attributes, media: [])
                    }
                    _ = tx.addMessages(messages, location: .Random)
                case "delete":
                    tx.deleteMessages((a[1] as! [Int32]).map(id), forEachMedia: nil)
                case "move":
                    tx.offsetPendingMessagesTimestamps(lowerBound: id(a[1] as! Int32),
                        excludeIds: Set((a[2] as! [Int32]).map(id)), timestamp: a[3] as! Int32)
                case "hole", "close":
                    let range = (a[1] as! Int32)...(a[2] as! Int32)
                    if name == "hole" {
                        tx.addHole(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: range)
                    } else {
                        tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: range)
                    }
                case "draft":
                    let location = PeerAndThreadId(peerId: peer, threadId: a[1] as? Int64)
                    tx.combineTypingDrafts(locations: [location]) { _, _ in
                        guard let text = a[2] as? String else { return nil }
                        return (42, 0, location.threadId, author, 35, text, [], false)
                    }
                case "info":
                    let info = StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()),
                        summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: a[2] as! Int32))
                    tx.setMessageHistoryThreadInfo(peerId: peer, threadId: a[1] as! Int64, info: info)
                default: fatalError("unknown replay action")
                }
            }
        })
    }
    apply(op[3] as! [[Any]])
    let thread = config["thread"] as? Int64
    let location = ChatLocationInput.peer(peerId: peer, threadId: thread)
    let anchor: HistoryViewInputAnchor
    if let n = config["at"] as? Int32 { anchor = .index(MessageIndex(id: id(n), timestamp: n * 10)) }
    else { anchor = config["at"] as? String == "lo" ? .lowerBound : .upperBound }
    let tag = (config["tag"] as? UInt32).map { MessageTags(rawValue: $0) }
    let inputTag: HistoryViewInputTag?
    if let custom = config["custom"] as? String { inputTag = .customTag(MemoryBuffer(data: bytes(custom)), tag) }
    else { inputTag = tag.map(HistoryViewInputTag.tag) }
    let signal = box.aroundMessageHistoryViewForLocation(location, anchor: anchor, ignoreMessagesInTimestampRange: nil,
        ignoreMessageIds: [], count: config["count"] as? Int ?? 20, fixedCombinedReadStates: nil,
        topTaggedMessageIdNamespaces: [], tag: inputTag, appendMessagesFromTheSameGroup: config["expand"] as? Bool ?? false,
        namespaces: .just([0]), orderStatistics: config["positions"] as? Bool == true ? .combinedLocation : [],
        keepingMessageIdsUnderHoles: Set((config["keep"] as? [Int32] ?? []).map(id)))
    let ready = DispatchSemaphore(value: 0)
    let updates = Atomic<[[Any]]>(value: [])
    let subscription = signal.start(next: { view, type, _ in
        let data: [Any]
        switch mode {
        case "read":
            data = holdbackProjection(view, peer, config["reads"] as! [[Int32]])
        case "search":
            data = holdbackSearch(view.entries, peer, config["queries"] as! [Any])
        case "reply":
            data = view.entries.map { e -> [Any] in
                let message = e.message
                return [message.id.id, message.associatedMessageIds.map { $0.id },
                        message.associatedMessageIds.map { message.associatedMessages[$0]?.text as Any }]
            }
        case "time":
            data = view.entries.map { [$0.index.id.id, $0.index.timestamp] }
        case "groups":
            data = view.entries.map { entry -> [Any] in
                let group = entry.message.groupInfo
                let members = view.entries.filter { group != nil && $0.message.groupInfo == group }
                return [entry.index.id.id, members.map { $0.index.id.id }]
            }
        case "text":
            data = view.entries.map { [$0.message.text, $0.isRead] as [Any] }
        case "positions":
            data = view.entries.map { [$0.index.id.id, $0.location?.index as Any, $0.location?.count as Any] as [Any] }
        default:
            data = view.entries.map { $0.index.id.id }
        }
        let row: [Any] = [String(describing: type), data]
        _ = updates.modify { $0 + [row] }
        ready.signal()
    })
    defer { subscription.dispose() }
    guard ready.wait(timeout: .now() + 15) == .success else { fatalError("holdback subscription timeout") }
    var result: [Any] = [updates.swap([])]
    for item in op.dropFirst(4) {
        apply(item as! [[Any]])
        barrier()
        result.append(updates.swap([]))
    }
    return result
}
