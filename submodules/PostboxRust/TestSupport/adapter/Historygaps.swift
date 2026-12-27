import Foundation
@testable import Postbox

private let gapsPeer = PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(516))
private let gapsSpace = PeerIdAndNamespace(peerId: gapsPeer, namespace: 0)
private func gapsId(_ n: Int32) -> MessageId { MessageId(peerId: gapsPeer, namespace: 0, id: n) }
private func gapsIndex(_ n: Int32) -> MessageIndex { MessageIndex(id: gapsId(n), timestamp: n * 10) }

private final class GapsReply: MessageAttribute {
    static let register: Void = declareEncodable(GapsReply.self, f: GapsReply.init(decoder:))
    let n: Int32
    var associatedMessageIds: [MessageId] { [gapsId(n)] }
    init(_ n: Int32) { self.n = n }
    init(decoder: PostboxDecoder) { n = decoder.decodeInt32ForKey("n", orElse: 0) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(n, forKey: "n") }
}

private func gapsInput(_ holes: [Int], _ read: Int32? = nil, _ sent: Int32? = nil) -> MessageHistoryViewExternalInput {
    MessageHistoryViewExternalInput(content: .thread(peerId: gapsPeer, id: 8, holes: [0: IndexSet(holes)]),
        maxReadIncomingMessageId: read.map(gapsId), maxReadOutgoingMessageId: sent.map(gapsId))
}

private func gapsView(_ db: PostboxImpl, _ spec: [String:Any]) -> MutableMessageHistoryView {
    let holes = spec["holes"] as? [Int] ?? []
    let input: MessageHistoryViewInput
    switch spec["input"] as? String {
    case "thread": input = .single(peerId: gapsPeer, threadId: 8)
    case "chat": input = .single(peerId: gapsPeer, threadId: nil)
    case "list": input = .external(.init(content: .messages(indices: (spec["list"] as! [Int32]).map(gapsIndex),
        holes: [:], userId: nil), maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil))
    default: input = .external(gapsInput(holes, spec["read"] as? Int32))
    }
    let anchor: HistoryViewInputAnchor
    if let n = spec["at"] as? Int32 { anchor = .index(gapsIndex(n)) }
    else if let n = spec["message"] as? Int32 { anchor = .message(gapsId(n)) }
    else if spec["at"] as? String == "unread" { anchor = .unread }
    else { anchor = spec["at"] as? String == "lo" ? .lowerBound : .upperBound }
    let tag = (spec["tag"] as? UInt32).map { HistoryViewInputTag.tag(MessageTags(rawValue: $0)) }
    return MutableMessageHistoryView(postbox: db, orderStatistics: [], clipHoles: true, trackHoles: true,
        peerIds: input, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], anchor: anchor,
        combinedReadStates: nil, transientReadStates: nil, tag: tag, appendMessagesFromTheSameGroup: spec["expand"] as? Bool ?? false,
        namespaces: .not([1]), count: spec["count"] as? Int ?? 12, topTaggedMessages: [:], additionalDatas: [])
}

private func gapsSample(_ db: PostboxImpl, _ spec: [String:Any]) -> [Any] {
    let mutable = gapsView(db, spec)
    if spec["refresh"] as? Bool == true { _ = mutable.refreshDueToExternalTransaction(postbox: db) }
    let view = MessageHistoryView(mutable)
    let hole = mutable.firstHole().map { value -> [Any] in
        let direction: [Int32]
        switch value.1 {
        case let .range(start,end): direction = [start.id,end.id]
        case let .aroundId(id): direction = [id.id]
        }
        if spec["describe"] as? Bool == true { return [value.0.description,value.1.description] }
        return [direction,value.2]
    }
    return [view.entries.map { $0.index.id.id },view.holeEarlier,view.holeLater,view.isLoading,
        view.maxReadIndex?.id.id as Any,hole as Any]
}

private func gapsValues(_ db: PostboxImpl) -> [Any] {
    let items = MessageHistoryView(gapsView(db, [:])).entries
    let view = MessageHistoryView(tag: nil, namespaces: .all, entries: items, holeEarlier: true,
                                  holeLater: false, isLoading: true)
    let first = items[0]
    let altered = MessageHistoryEntry(message: first.message, isRead: !first.isRead, location: first.location,
                                      monthLocation: nil, attributes: first.attributes)
    let positions = items.indices.map { MessageHistoryEntryLocation(index: $0,count: items.count).predecessor?.index as Any }
    let values = [gapsInput([]),gapsInput([]),gapsInput([1]),gapsInput([],1),gapsInput([],nil,1)]
    var inputs = Set(values.map { MessageHistoryInput.external($0,nil) })
    inputs.insert(.automatic(threadId: nil, tagInfo: nil))
    inputs.insert(.automatic(threadId: 1, tagInfo: nil))
    let comparison = values.map { value in values.map { $0 == value } }
    let raw = db.messageHistoryTable.getMessage(first.index)!
    let intermediate = MutableMessageHistoryEntry.IntermediateMessageEntry(raw,nil,nil)
    let rendered = MutableMessageHistoryEntry.MessageEntry(.init(message: first.message, location: nil, monthLocation: nil,
        attributes: first.attributes),reloadAssociatedMessages: false,reloadPeers: false)
    let top = MessageHistoryTopTaggedMessage.intermediate(raw)
    let tags = [intermediate.tags.rawValue,rendered.tags.rawValue]
    return [view.entries.map { $0.index.id.id }, view.holeEarlier,view.holeLater,view.isLoading,view.isLoadingEarlier,
            view.anchorIndex == .lowerBound,first == view.entries[0],first == altered,positions,comparison,inputs.count,
            tags,top.id.id,intermediate.updatedTimestamp(70).index.timestamp]
}

private func gapsState(_ db: PostboxImpl, anchor: Int32, thread: Int64, limit: Int) -> HistoryViewLoadedState {
    HistoryViewLoadedState(anchor: .index(gapsIndex(anchor)), tag: nil, appendMessagesFromTheSameGroup: false,
        namespaces: .all, statistics: [], ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [gapsId(11)],
        halfLimit: limit, locations: .single(peerId: gapsPeer, threadId: thread), postbox: db,
        holes: HistoryViewHoles(holesBySpace: [:]))
}

private func gapsChanges(_ db: PostboxImpl, _ actions: [[Any]]) -> [Any] {
    let state = gapsState(db,anchor: 5,thread: 8,limit: 3)
    func rows() -> [[Int32]] {
        guard let entries = state.orderedEntriesBySpace[gapsSpace] else { return [] }
        return (entries.lowerOrAtAnchor + entries.higherThanAnchor).map { [$0.index.id.id,$0.index.timestamp] }
    }
    var reads: [Any] = [rows()]
    for a in actions {
        let n = a[1] as! Int32
        let index = n < 0 ? gapsIndex(-n).withNamespace(1) : gapsIndex(n)
        let changed: Bool
        switch a[0] as! String {
        case "move":
            changed = state.updateTimestamp(postbox: db, index: index, timestamp: a[2] as! Int32)
        case "group":
            changed = state.updateGroupInfo(mapping: [index.id: MessageGroupInfo(stableId: 9)])
        case "buffer":
            changed = state.updateEmbeddedMedia(index: index, buffer: ReadBuffer(data: Data(repeating: 0,count: 4)))
        case "put":
            let message = db.messageHistoryTable.getMessage(index)!
            changed = state.add(entry: .IntermediateMessageEntry(message,nil,nil))
        case "delete": changed = state.remove(index: index)
        case "peer": changed = state.updatePeers(postbox: db, updatedPeers: [:])
        case "story": changed = state.updateStories(postbox: db, updatedStories: [])
        default: fatalError("unknown history state action")
        }
        reads.append([changed,rows()] as [Any])
    }
    return reads
}

private func gapsReplies(_ db: PostboxImpl, _ actions: [[Any]]) -> [Any] {
    let state = gapsState(db,anchor: 5,thread: 99,limit: 12)
    var reads: [Any] = []
    for a in actions {
        switch a[0] as! String {
        case "add":
            let message = db.getMessage(gapsId(a[1] as! Int32))!
            let entry = MessageHistoryMessageEntry(message: message,location: nil,monthLocation: nil,
                attributes: .init(authorIsContact: false))
            _ = state.add(entry: .MessageEntry(entry,reloadAssociatedMessages: false,reloadPeers: false))
        case "drop":
            _ = state.remove(index: gapsIndex(a[1] as! Int32))
        case "refill":
            state.spacesWithRemovals.insert(gapsSpace)
            _ = state.completeAndSample(postbox: db, clipHoles: true, keptMessageIds: [])
        default: fatalError("unknown association action")
        }
        let ordered = state.orderedEntriesBySpace[gapsSpace]!
        let refs = ordered.indicesForAssociatedMessageId(gapsId(1))?.map { $0.id.id }.sorted()
        reads.append(refs as Any)
    }
    return reads
}

private func gapsLoading(_ db: PostboxImpl, _ actions: [[Any]]) -> [Any] {
    let loading = HistoryViewLoadingState(postbox: db, locations: .external(gapsInput([3,4,5])),
        tag: nil,threadId: 8,namespaces: .all,messageId: gapsId(4),halfLimit: 10)
    let loaded = gapsState(db,anchor: 4,thread: 8,limit: 8)
    loaded.holes = loading.holes
    var rows: [Any] = []
    for a in actions {
        let range = (a[1] as! Int32)...(a[2] as! Int32)
        let insert = a[0] as! String == "insert"
        let pending = insert ? loading.insertHole(space:gapsSpace,range:range) : loading.removeHole(space:gapsSpace,range:range)
        let live = insert ? loaded.insertHole(space:gapsSpace,range:range) : loaded.removeHole(space:gapsSpace,range:range)
        let next: Any
        switch loading.checkAndSample(postbox: db) {
        case let .loadHole(_,_,_,_,n): next = n
        case .ready: next = NSNull()
        }
        rows.append([pending,live,Array(loading.holes.holesBySpace[gapsSpace] ?? IndexSet()),next] as [Any])
    }
    return rows
}

func historygapsProbe(_ op: [Any]) -> [Any] {
    _ = GapsReply.register
    let mode = op[1] as! String
    let specs = op[2] as! [[Int32]]
    first(box.transaction { tx -> Void in
        let messages = specs.map { pair -> StoreMessage in
            let n = pair[0]
            let attrs: [MessageAttribute] = mode == "replies" ? [GapsReply(1)] : []
            return StoreMessage(id: gapsId(n), customStableId: nil, globallyUniqueId: nil,
                groupingKey: pair.count > 3 ? Int64(pair[3]) : nil, threadId: 8,
                timestamp: pair.count > 1 ? pair[1] : n * 10, flags: [.Incoming],
                tags: MessageTags(rawValue: pair.count > 2 ? UInt32(pair[2]) : 1),
                globalTags: [],localTags: [],forwardInfo: nil,authorId: nil,text: "m\(n)",attributes: attrs,media: [])
        }
        if !messages.isEmpty { _ = tx.addMessages(messages,location: .Random) }
    })
    return first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        switch mode {
        case "views": return (op[3] as! [[String:Any]]).map { gapsSample(db,$0) }
        case "values": return gapsValues(db)
        case "changes": return gapsChanges(db,op[3] as! [[Any]])
        case "replies": return gapsReplies(db,op[3] as! [[Any]])
        case "loading": return gapsLoading(db,op[3] as! [[Any]])
        default: fatalError("unknown history gap probe")
        }
    })
}
