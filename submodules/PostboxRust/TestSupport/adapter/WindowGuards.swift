import Foundation
import SwiftSignalKit
@testable import Postbox

func windowGuard(_ name: String, _ box: Postbox) {
    first(box.transaction { tx in
        let db = tx.postboxImpl!
        let peer = PeerId(42)
        let space = PeerIdAndNamespace(peerId: peer, namespace: 0)
        let index = MessageIndex(id: MessageId(peerId: peer, namespace: 0, id: 2), timestamp: 10)
        let single = MessageHistoryViewInput.single(peerId: peer, threadId: nil)
        let custom = HistoryViewInputTag.customTag(MemoryBuffer(data: Data([7])), nil)
        func external(_ content: MessageHistoryViewExternalInput.Content) -> MessageHistoryViewInput {
            .external(.init(content: content, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil))
        }
        func load(_ input: MessageHistoryViewInput, _ tag: HistoryViewInputTag?, _ anchor: HistoryViewInputAnchor = .upperBound) {
            _ = HistoryViewState(postbox: db, inputAnchor: anchor, tag: tag, appendMessagesFromTheSameGroup: false,
                namespaces: .all, statistics: [], ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], halfLimit: 4, locations: input)
        }
        func entry(_ id: Int32, _ timestamp: Int32) -> MutableMessageHistoryEntry {
            let raw = IntermediateMessage(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer, namespace: 0, id: id),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp,
                flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, authorId: nil,
                text: "", attributesData: ReadBuffer(data: Data()), embeddedMediaData: ReadBuffer(data: Data()), referencedMedia: [])
            return .IntermediateMessageEntry(raw, nil, nil)
        }
        let list = external(.messages(indices: [index], holes: [:], userId: nil))
        let thread = external(.thread(peerId: peer, id: 9, holes: [:]))
        switch name {
        case "window_missing": load(list, nil)
        case "window_thread_tag": load(thread, custom)
        case "window_list_tag": load(list, custom)
        case "window_hole_tag": load(external(.thread(peerId: peer, id: 9, holes: [0: IndexSet(integer: 8)])), custom)
        case "window_unread": load(single, nil, .unread)
        default:
            let count = name == "window_custom_count"
            let state = HistoryViewLoadedState(anchor: .index(index), tag: count ? custom : nil, appendMessagesFromTheSameGroup: false,
                namespaces: .all, statistics: count ? [.combinedLocation] : [], ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: [], halfLimit: 4, locations: count ? single : thread, postbox: db, holes: .init(holesBySpace: [:]))
            let lower = entry(2, 10)
            let higher = entry(3, 11)
            _ = state.add(entry: lower)
            _ = state.add(entry: higher)
            switch name {
            case "window_duplicate_lower": _ = state.add(entry: lower)
            case "window_duplicate_higher": _ = state.add(entry: higher)
            case "window_order_lower":
                state.orderedEntriesBySpace[space]!.insertLowerOrAtAnchorAtArrayIndex(1, value: entry(1, 9))
                state.orderedEntriesBySpace[space]!.fixMonotony()
            case "window_order_higher":
                state.orderedEntriesBySpace[space]!.insertHigherThanAnchorAtArrayIndex(0, value: entry(4, 12))
                state.orderedEntriesBySpace[space]!.fixMonotony()
            case "window_custom_count":
                state.spacesWithRemovals.insert(space)
                _ = state.completeAndSample(postbox: db, clipHoles: true, keptMessageIds: [])
            case "window_range_lower", "window_range_higher":
                if name == "window_range_lower" {
                    _ = state.add(entry: entry(4, 9))
                } else {
                    _ = state.add(entry: entry(1, 12))
                }
                state.holes = .init(holesBySpace: [space: IndexSet(integer: 8)])
                _ = state.completeAndSample(postbox: db, clipHoles: true, keptMessageIds: [])
            default: preconditionFailure(name)
            }
        }
    })
}
