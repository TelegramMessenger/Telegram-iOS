import Foundation
import SwiftSignalKit
@testable import Postbox

private let replayOwner = PeerId(9930)
private let replaySender = PeerId(9931)

private func replayId(_ n: Int32) -> MessageId {
    MessageId(peerId: replayOwner, namespace: 0, id: n)
}

private final class ReplayLinks: CachedPeerData, PeerChatState, MessageAttribute {
    let numbers: [Int32]
    let peerIds = Set<PeerId>()
    var messageIds: Set<MessageId> { Set(associatedMessageIds) }
    var associatedHistoryMessageId: MessageId? { nil }
    var associatedMessageIds: [MessageId] { numbers.map(replayId) }
    var associatedStoryIds: [StoryId] { [StoryId(peerId: replaySender, id: 8)] }
    init(_ numbers: [Int32]) { self.numbers = numbers }
    init(decoder: PostboxDecoder) { numbers = decoder.decodeInt32ArrayForKey("n") }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32Array(numbers, forKey: "n") }
    func isEqual(to other: CachedPeerData) -> Bool { numbers == (other as? ReplayLinks)?.numbers }
    func equals(_ other: PeerChatState) -> Bool { numbers == (other as? ReplayLinks)?.numbers }
}

private final class ReplayAttachment: Media {
    let label: String
    let peerIds: [PeerId]
    let id: MediaId? = MediaId(namespace: 31, id: 900)
    var storyIds: [StoryId] { [StoryId(peerId: replaySender, id: 7)] }
    init(_ label: String, _ peer: Int64) {
        self.label = label
        peerIds = [PeerId(peer)]
    }
    convenience init(decoder: PostboxDecoder) {
        self.init(decoder.decodeStringForKey("l", orElse: ""), decoder.decodeInt64ForKey("p", orElse: 0))
    }
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(label, forKey: "l")
        encoder.encodeInt64(peerIds[0].toInt64(), forKey: "p")
    }
    func isEqual(to other: Media) -> Bool { label == (other as? ReplayAttachment)?.label && peerIds == other.peerIds }
    func isSemanticallyEqual(to other: Media) -> Bool { isEqual(to: other) }
}

private let registerReplayTypes: Void = {
    declareEncodable(ReplayLinks.self, f: ReplayLinks.init(decoder:))
    declareEncodable(ReplayAttachment.self, f: ReplayAttachment.init(decoder:))
}()

private func replayTransaction(_ actions: [[Any]]) {
    first(box.transaction { tx -> Void in
        for action in actions {
            let command = action[0] as! String
            switch command {
            case "peers":
                let peers = action.dropFirst().map { raw -> FixturePeer in
                    let fields = raw as! [Any]
                    let peer = PeerId(fields[0] as! Int64)
                    return FixturePeer(id: peer, title: fields[1] as! String, isForum: peer == replayOwner)
                }
                tx.updatePeersInternal(peers) { _, new in new }
            case "put":
                let options = action[2] as! [String: Any]
                let messages = (action[1] as! [Int32]).map { n -> StoreMessage in
                    var attributes: [MessageAttribute] = []
                    if let refs = options["refs"] as? [Int32] { attributes.append(ReplayLinks(refs)) }
                    var media: [Media] = []
                    if let label = options["media"] as? String { media.append(ReplayAttachment(label, 9932)) }
                    return StoreMessage(id: replayId(n), customStableId: nil, globallyUniqueId: nil,
                        groupingKey: options["group"] as? Int64, threadId: options["thread"] as? Int64,
                        timestamp: n * 10, flags: options["out"] as? Bool == true ? [] : [.Incoming],
                        tags: MessageTags(rawValue: options["tag"] as? UInt32 ?? 0), globalTags: [], localTags: [],
                        forwardInfo: nil, authorId: PeerId(options["author"] as? Int64 ?? 9931),
                        text: "m\(n)", attributes: attributes, media: media)
                }
                _ = tx.addMessages(messages, location: .Random)
            case "remove":
                tx.deleteMessages((action[1] as! [Int32]).map(replayId), forEachMedia: nil)
            case "media":
                let replacement = (action[1] as? String).map { ReplayAttachment($0, action[2] as! Int64) }
                _ = tx.updateMedia(MediaId(namespace: 31, id: 900), update: replacement)
            case "cache":
                let links = ReplayLinks(action[1] as! [Int32])
                tx.updatePeerCachedData(peerIds: [replayOwner]) { _, _ in links }
            case "chat":
                tx.setPeerChatState(replayOwner, state: ReplayLinks(action[1] as! [Int32]))
            case "story":
                let story = StoryId(peerId: replaySender, id: action[1] as! Int32)
                tx.setStory(id: story, value: CodableEntry(data: bytes(action[2] as! String)))
            case "items":
                let items = (action[1] as! [Int32]).map { n in
                    StoryItemsTableEntry(value: CodableEntry(data: Data([1])), id: n, expirationTimestamp: nil,
                        isCloseFriends: n == 8, isLiveStream: false)
                }
                tx.setStoryItems(peerId: replaySender, items: items)
            case "seen":
                tx.setPeerStoryState(peerId: replaySender,
                    state: StoredStoryPeerState(entry: CodableEntry(data: Data([1])), maxSeenId: action[1] as! Int32))
            case "topic":
                let info = (action[2] as? Int32).map { maxRead in
                    StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()), summary: .init(
                        totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: maxRead))
                }
                tx.setMessageHistoryThreadInfo(peerId: replayOwner, threadId: action[1] as! Int64, info: info)
            case "include":
                tx.updatePeerChatListInclusion(replayOwner, inclusion: .ifHasMessagesOrOneOf(
                    groupId: .root, pinningIndex: nil, minTimestamp: nil))
            case "read":
                let n = action[1] as! Int32
                let count = action[2] as! Int32
                let state: PeerReadState
                if let time = action[3] as? Int32 {
                    let index = MessageIndex(id: replayId(n), timestamp: time)
                    state = .indexBased(maxIncomingReadIndex: index, maxOutgoingReadIndex: index, count: count, markedUnread: false)
                } else {
                    state = .idBased(maxIncomingReadId: n, maxOutgoingReadId: 0, maxKnownId: 100, count: count, markedUnread: false)
                }
                tx.resetIncomingReadStates([replayOwner: [0: state]])
            default: fatalError("unknown replay action")
            }
        }
    })
}

private func replayOffsets(_ entry: MessageHistoryEntry) -> [Any] {
    let message = entry.message
    let raw = IntermediateMessage(stableId: message.stableId, stableVersion: message.stableVersion, id: message.id,
        globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: message.timestamp,
        flags: message.flags, tags: message.tags, globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
        authorId: nil, text: message.text, attributesData: ReadBuffer(data: Data()), embeddedMediaData: ReadBuffer(data: Data()),
        referencedMedia: [])
    let rendered = MessageHistoryMessageEntry(message: message, location: nil, monthLocation: nil, attributes: entry.attributes)
    let entries: [MutableMessageHistoryEntry] = [.IntermediateMessageEntry(raw, nil, nil),
        .MessageEntry(rendered, reloadAssociatedMessages: false, reloadPeers: false)]
    let earlier = message.index.peerLocalPredecessor()
    let later = message.index.peerLocalSuccessor()
    return entries.map { item -> [Any] in
        let placed = item.updatedLocation(.init(index: 2, count: 5)).updatedMonthLocation(.init(indexInMonth: 3))
        let changes = [item.offsetLocationForInsertedIndex(earlier),item.offsetLocationForRemovedIndex(later),
            placed.offsetLocationForInsertedIndex(earlier),placed.offsetLocationForInsertedIndex(later),
            placed.offsetLocationForRemovedIndex(earlier),placed.offsetLocationForRemovedIndex(later)]
        return changes.map { updated -> [Any] in
            let l: MessageHistoryEntryLocation?
            let month: MessageHistoryEntryMonthLocation?
            switch updated {
            case let .IntermediateMessageEntry(_, location, m): l = location; month = m
            case let .MessageEntry(value, _, _): l = value.location; month = value.monthLocation
            }
            return [l?.index as Any, l?.count as Any, month?.indexInMonth as Any]
        }
    }
}

private func replaySnapshot(_ view: MessageHistoryView, mode: String) -> [Any] {
    switch mode {
    case "offsets": return replayOffsets(view.entries[0])
    case "forum":
        return view.entries.map { [$0.message.id.id, $0.isRead] as [Any] }
    case "metadata":
        return view.additionalData.map { data -> Any in
            switch data {
            case let .cachedPeerData(_, cached): return (cached as? ReplayLinks)?.numbers as Any
            case let .cachedPeerDataMessages(_, messages): return messages?.values.map { $0.text }.sorted() as Any
            case let .peerChatState(_, state): return (state as? ReplayLinks)?.numbers as Any
            case let .message(_, messages): return messages.map { $0.text }
            default: fatalError("unexpected history metadata")
            }
        }
    case "stories":
        let stats = view.peerStoryStats[replaySender].map { [$0.totalCount, $0.unseenCount, $0.hasUnseenCloseFriends] as [Any] }
        let rows = view.entries.map { e in
            e.message.associatedStories.map { ($0.key.id, hex($0.value.data)) }.sorted { $0.0 < $1.0 }.map { [$0.0,$0.1] as [Any] }
        }
        return [stats as Any, rows]
    case "media":
        return view.entries.map { e -> [Any] in
            let labels = e.message.media.map { ($0 as! ReplayAttachment).label }
            let names = [9932,9933].compactMap { (e.message.peers[PeerId(Int64($0))] as? FixturePeer)?.title }
            return [e.message.id.id, labels, names]
        }
    case "replies":
        return view.entries.map { e -> [Any] in
            let references = e.message.associatedMessageIds.map { id -> Any in
                (e.message.associatedMessages[id]?.author as? FixturePeer)?.title as Any
            }
            return [e.index.id.id,(e.message.author as? FixturePeer)?.title as Any,references]
        }
    default:
        let location: Any
        switch view.anchorIndex {
        case .upperBound: location = "upper"
        case .lowerBound: location = "lower"
        case let .message(index): location = [index.id.id,index.timestamp]
        }
        return [location,view.entries.map { $0.message.id.id },view.isAddedToChatList]
    }
}

func replayProbe(_ op: [Any]) -> [Any] {
    _ = registerReplayTypes
    let mode = op[1] as! String
    let options = op[2] as! [String:Any]
    for batch in op[3] as! [[[Any]]] { replayTransaction(batch) }
    let thread = options["thread"] as? Int64
    let location = ChatLocationInput.peer(peerId: replayOwner, threadId: thread)
    let metadata: [AdditionalMessageHistoryViewData] = mode == "metadata" ?
        [.cachedPeerData(replayOwner), .cachedPeerDataMessages(replayOwner), .peerChatState(replayOwner), .message(replayId(2))] : []
    let anchor: HistoryViewInputAnchor
    if mode == "unread" { anchor = .unread }
    else if let n = options["at"] as? Int32 { anchor = .index(MessageIndex(id: replayId(n), timestamp: n * 10)) }
    else { anchor = .upperBound }
    let skip = (options["skip"] as? [Int32]).map { $0[0]...$0[1] }
    let tag = (options["tag"] as? UInt32).map { HistoryViewInputTag.tag(MessageTags(rawValue: $0)) }
    let signal = box.aroundMessageHistoryViewForLocation(location, anchor: anchor, ignoreMessagesInTimestampRange: skip,
        ignoreMessageIds: [], count: options["count"] as? Int ?? 20, fixedCombinedReadStates: nil,
        topTaggedMessageIdNamespaces: [], tag: tag, appendMessagesFromTheSameGroup: options["expand"] as? Bool ?? false,
        namespaces: .just([0]), orderStatistics: [], additionalData: metadata)
    let ready = DispatchSemaphore(value: 0)
    let snapshots = Atomic<[[Any]]>(value: [])
    let subscription = signal.start(next: { view, _, _ in
        let row = replaySnapshot(view, mode: mode)
        _ = snapshots.modify { $0 + [row] }
        ready.signal()
    })
    defer { subscription.dispose() }
    guard ready.wait(timeout: .now() + 15) == .success else { fatalError("history replay timeout") }
    var results: [Any] = [snapshots.swap([])]
    for batch in op.dropFirst(4) {
        replayTransaction(batch as! [[Any]])
        barrier()
        results.append(snapshots.swap([]))
    }
    return results
}
