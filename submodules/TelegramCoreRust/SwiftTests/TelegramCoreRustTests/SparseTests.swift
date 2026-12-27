import XCTest
import Postbox
@testable import TelegramCore

private typealias SparseInput = [String: Any]

private func sparsePeer(_ x: SparseInput) -> PeerId {
    PeerId(Int64(x["peer"] as! String)!)
}

private func sparseMessage(id: MessageId, stableVersion: UInt32) -> Message {
    Message(stableId: UInt32(bitPattern: id.id), stableVersion: stableVersion, id: id, globallyUniqueId: nil,
            groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [],
            localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [],
            peers: .init(), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:],
            associatedThreadInfo: nil, associatedStories: [:])
}

private func messageId(_ row: [Any]) -> MessageId {
    MessageId(peerId: PeerId(Int64(row[0] as! String)!), namespace: Namespaces.Message.Cloud, id: row[1] as! Int32)
}

private func pair(_ id: MessageId) -> [Any] {
    [String(id.peerId.toInt64()), id.id]
}

private func focusValue(_ index: MessageIndex?) -> Any {
    guard let index else { return NSNull() }
    return pair(index.id) + [index.timestamp]
}

private func skeleton(_ x: SparseInput) -> SparseMessageSkeleton? {
    guard let positions = x["positions"] as? [[Int]] else { return nil }
    let entries = positions.map { SparseMessagePosition(id: Int32($0[0]), date: Int32($0[1]), offset: $0[2]) }
    var result = sparseMessageSkeleton(peerId: sparsePeer(x), positions: entries, totalCount: x["count"] as! Int, includeLeadingRange: x["leading"] as! Bool)
    for row in x["loaded"] as? [[Int32]] ?? [] {
        let index = Int(row[0])
        guard case let .anchor(id, timestamp, _) = result.items[index] else { fatalError() }
        let message = sparseMessage(id: MessageId(peerId: id.peerId, namespace: id.namespace, id: row[1]), stableVersion: UInt32(row[2]))
        result.items[index] = .anchor(id: id, timestamp: timestamp, message: message)
    }
    return result
}

private func segment(_ x: SparseInput) -> (state: SparseMessageList.State, final: Bool) {
    let peer = sparsePeer(x)
    let top = (x["top"] as? [[Any]] ?? []).map { sparseMessage(id: messageId($0), stableVersion: 0) }
    let positions = skeleton(x)
    let result = sparseMessageListSegmentItems(peerId: peer, topMessages: top, skeleton: positions)
    let state = SparseMessageList.State(items: result.items, totalCount: result.totalCount, isLoading: x["loading"] as? Bool ?? false)
    return (state, sparseMessageListSegmentCountIsFinal(peerId: peer, topMessages: top, skeleton: positions))
}

private func encode(_ state: SparseMessageList.State) -> SparseInput {
    let rows: [[Any]] = state.items.map { item in
        switch item.content {
        case let .message(message, local):
            return [item.index, local ? "local" : "loaded", String(message.id.peerId.toInt64()), message.id.id]
        case let .placeholder(id, timestamp):
            return [item.index, "placeholder", String(id.peerId.toInt64()), id.id, timestamp]
        }
    }
    return ["items": rows, "count": state.totalCount, "loading": state.isLoading]
}

final class SparseTests: XCTestCase {
    func testSparseMessageList() throws {
        try replay("sparse-list") { x in
            let main = x["main"] as? SparseInput
            let legacy = x["legacy"] as? SparseInput
            let focus = (x["focus"] as? [Any]).map { MessageIndex(id: messageId($0), timestamp: $0[2] as! Int32) }
            func long(_ key: String) -> Int64? { (x[key] as? String).map { Int64($0)! } }
            func peer(_ key: String) -> PeerId? { long(key).map { PeerId($0) } }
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
                let value = sparseMessageListFocus(initialMessageIndex: focus, peerId: peer("peer")!, threadId: long("thread"))
                return [focusValue(value.main), focusValue(value.legacy)]
            case "change":
                let value = sparseMessageListLegacyPeerChange(currentPeerId: peer("current"), updatedPeerId: peer("updated"), focus: focus)
                return [value.replacesSegment, focusValue(value.focus)] as [Any]
            case "hole":
                let target = sparseMessageListHoleTarget(requested: messageId(x["requested"] as! [Any]), mainPeerId: sparsePeer(main!), mainSkeleton: main.flatMap(skeleton), legacyPeerId: legacy.map(sparsePeer), legacySkeleton: legacy.flatMap(skeleton))
                guard let target else { return NSNull() }
                return [target.segment == .main ? "main" : "legacy", pair(target.anchor)] as [Any]
            default: fatalError()
            }
        }
    }
}
