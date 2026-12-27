typealias PeerId = Int64

public struct MessageId: Equatable {
    let peerId: PeerId
    let namespace: Int32
    let id: Int32
}

struct MessageIndex: Equatable {
    let id: MessageId
    let timestamp: Int32
}

public struct Message {
    let id: MessageId
    let stableVersion: UInt32
}

enum Namespaces {
    enum Message {
        static let Cloud: Int32 = 0
    }
}

typealias ExtractedState = State
enum SparseMessageList {
    typealias State = ExtractedState
}

typealias Object = [String: Any]

func messageId(_ row: [Any]) -> MessageId {
    MessageId(peerId: Int64(row[0] as! String)!, namespace: 0, id: row[1] as! Int32)
}

func pair(_ id: MessageId) -> [Any] {
    [String(id.peerId), id.id]
}

func focusValue(_ index: MessageIndex?) -> Any {
    guard let index else { return NSNull() }
    return pair(index.id) + [index.timestamp]
}

func skeleton(_ x: Object) -> SparseMessageSkeleton? {
    guard let positions = x["positions"] as? [[Int]] else { return nil }
    let entries = positions.map { SparseMessagePosition(id: Int32($0[0]), date: Int32($0[1]), offset: $0[2]) }
    var result = sparseMessageSkeleton(peerId: Int64(x["peer"] as! String)!, positions: entries, totalCount: x["count"] as! Int, includeLeadingRange: x["leading"] as! Bool)
    for row in x["loaded"] as? [[Int32]] ?? [] {
        let index = Int(row[0])
        guard case let .anchor(id, timestamp, _) = result.items[index] else { fatalError() }
        let message = Message(id: MessageId(peerId: id.peerId, namespace: id.namespace, id: row[1]), stableVersion: UInt32(row[2]))
        result.items[index] = .anchor(id: id, timestamp: timestamp, message: message)
    }
    return result
}

func segment(_ x: Object) -> (state: State, final: Bool) {
    let peer = Int64(x["peer"] as! String)!
    let top = (x["top"] as? [[Any]] ?? []).map { Message(id: messageId($0), stableVersion: 0) }
    let positions = skeleton(x)
    let result = sparseMessageListSegmentItems(peerId: peer, topMessages: top, skeleton: positions)
    let state = State(items: result.items, totalCount: result.totalCount, isLoading: x["loading"] as? Bool ?? false)
    return (state, sparseMessageListSegmentCountIsFinal(peerId: peer, topMessages: top, skeleton: positions))
}

func encode(_ state: State) -> Object {
    let rows: [[Any]] = state.items.map { item in
        switch item.content {
        case let .message(message, local):
            return [item.index, local ? "local" : "loaded", String(message.id.peerId), message.id.id]
        case let .placeholder(id, timestamp):
            return [item.index, "placeholder", String(id.peerId), id.id, timestamp]
        }
    }
    return ["items": rows, "count": state.totalCount, "loading": state.isLoading]
}

func run(_ x: Object) -> Any {
    let main = x["main"] as? Object
    let legacy = x["legacy"] as? Object
    let focus = (x["focus"] as? [Any]).map { MessageIndex(id: messageId($0), timestamp: $0[2] as! Int32) }
    func peer(_ key: String) -> PeerId? { (x[key] as? String).map { Int64($0)! } }
    switch x["op"] as! String {
    case "anchors":
        let value = skeleton(main!)!
        return [value.firstAnchorIsLoaded, value.lastAnchorIsLoaded]
    case "equal":
        return skeleton(main!) == skeleton(legacy!)
    case "segment":
        let value = segment(main!)
        var result = encode(value.state)
        result["final"] = value.final
        return result
    case "merge":
        let value = main.map(segment)
        let state = mergedSparseMessageListState(main: value?.state, mainCountIsFinal: value?.final ?? false, legacy: legacy.map(segment)?.state, holdForLegacyFocus: x["hold"] as! Bool)
        guard let state else { return NSNull() }
        var result = encode(state)
        result["held"] = focusValue(sparseMessageListHeldFocus(afterPublishing: state, focus: focus))
        return result
    case "focus":
        let value = sparseMessageListFocus(initialMessageIndex: focus, peerId: peer("peer")!, threadId: peer("thread"))
        return [focusValue(value.main), focusValue(value.legacy)]
    case "change":
        let value = sparseMessageListLegacyPeerChange(currentPeerId: peer("current"), updatedPeerId: peer("updated"), focus: focus)
        return [value.replacesSegment, focusValue(value.focus)] as [Any]
    case "hole":
        let target = sparseMessageListHoleTarget(requested: messageId(x["requested"] as! [Any]), mainPeerId: Int64(main!["peer"] as! String)!, mainSkeleton: main.flatMap(skeleton), legacyPeerId: legacy.map { Int64($0["peer"] as! String)! }, legacySkeleton: legacy.flatMap(skeleton))
        guard let target else { return NSNull() }
        return [target.segment == .main ? "main" : "legacy", pair(target.anchor)] as [Any]
    default: fatalError()
    }
}
