import Foundation
import SwiftSignalKit
@testable import Postbox

private let gapStore: PostboxImpl = {
    let queue = Queue(name: "messagegaps.fixture")
    let path = directory + "/messagegaps"
    var store: PostboxImpl!
    queue.sync {
        let db = SqliteValueBox(basePath: path, queue: queue, isTemporary: true, isReadOnly: false, useCaches: true,
            removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        store = PostboxImpl(queue: queue, basePath: path, seedConfiguration: seed, valueBox: db,
            timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, tempDir: nil,
            useCaches: true, isInTransaction: Atomic(value: false))
    }
    return store
}()

private func gapMediaId(_ id: Int64) -> MediaId { MediaId(namespace: 17, id: id) }

private final class GapMedia: Media, MessageAttribute {
    static let register: Void = declareEncodable(GapMedia.self, f: GapMedia.init(decoder:))
    let number: Int64?
    var id: MediaId? { number.map(gapMediaId) }
    var peerIds: [PeerId] { [PeerId(31)] }
    var associatedPeerIds: [PeerId] { [PeerId(32)] }
    var storyIds: [StoryId] { [StoryId(peerId: PeerId(31), id: 1)] }
    var associatedStoryIds: [StoryId] { [StoryId(peerId: PeerId(32), id: 2)] }
    var indexableText: String? { number.map { "attachment\($0)" } }
    init(_ n: Int64?) { number = n }
    init(decoder: PostboxDecoder) { number = decoder.decodeOptionalInt64ForKey("n") }
    func encode(_ encoder: PostboxEncoder) {
        if let number { encoder.encodeInt64(number, forKey: "n") }
    }
    func isEqual(to other: Media) -> Bool { id == other.id }
    func isSemanticallyEqual(to other: Media) -> Bool { isEqual(to: other) }
}

private func gapMessage(_ peer: PeerId, _ n: Int32, _ options: [String:Any]) -> StoreMessage {
    var attributes: [MessageAttribute] = []
    if let key = options["custom"] as? String { attributes.append(FixtureTag(key)) }
    if options["links"] as? Bool == true { attributes.append(GapMedia(nil)) }
    let media = (options["media"] as? [Int64] ?? []).map { GapMedia($0) }
    let id = MessageId(peerId: peer, namespace: 0, id: n)
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil,
        groupingKey: options["group"] as? Int64, threadId: options["thread"] as? Int64,
        timestamp: options["time"] as? Int32 ?? n * 10, flags: StoreMessageFlags(rawValue: options["flags"] as? UInt32 ?? 0),
        tags: MessageTags(rawValue: options["tag"] as? UInt32 ?? 0), globalTags: [], localTags: [],
        forwardInfo: nil, authorId: (options["author"] as? Int64).map(PeerId.init), text: options["text"] as? String ?? "gap",
        attributes: attributes, media: media)
}

private func gapAction(_ tx: Transaction, _ peer: PeerId, _ a: [Any]) -> Any? {
    let history = gapStore.messageHistoryTable
    let ids = gapStore.messageHistoryIndexTable
    let media = gapStore.mediaTable
    func id(_ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
    func index(_ n: Int32) -> MessageIndex { MessageIndex(id: id(n), timestamp: n * 10) }
    func n(_ i: Int) -> Int32 { a[i] as! Int32 }
    func mediaId(_ i: Int) -> MediaId { gapMediaId(a[i] as! Int64) }
    func tag(_ i: Int) -> MessageTags? { (a[i] as? UInt32).map { MessageTags(rawValue: $0) } }
    func custom(_ i: Int) -> MemoryBuffer? { (a[i] as? String).map { MemoryBuffer(data: bytes($0)) } }
    let name = a[0] as! String
    switch name {
    case "put":
        for number in a[1] as! [Int32] {
            _ = tx.addMessages([gapMessage(peer, number, a[2] as! [String:Any])], location: .Random)
        }
    case "rewrite":
        tx.updateMessage(id(n(1))) { _ in .update(gapMessage(peer, n(2), a[3] as! [String:Any])) }
    case "delete": tx.deleteMessages((a[1] as! [Int32]).map(id), forEachMedia: nil)
    case "debug": return ids.debugList(peer, namespace: 0).map { [$0.id.id, $0.timestamp] }
    case "neighbors":
        return [ids.indexForId(higherThan: id(n(1)))?.id.id as Any,
            ids.earlierEntries(id: id(n(1)), count: a[2] as! Int).map { $0.id.id }] as [Any]
    case "lookup":
        let i = index(n(1))
        return [history.exists(index: i), history.getMessage(i)?.timestamp as Any,
            ids.closestIndex(id: i.id)?.id.id as Any, ids.closestIndex(peerId: peer, namespace: 0, below: n(1))?.id.id as Any,
            ids.closestIndex(peerId: peer, namespace: 0, above: n(1))?.id.id as Any] as [Any]
    case "top": return [history.topMessage(peerId: peer)?.id.id as Any, ids.top(peer, namespace: 0)?.id.id as Any]
    case "close":
        tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: n(1)...n(2))
    case "stats":
        let list = a[1] as! [Int32]
        let x = ids.incomingMessageCountInIds(peer, namespace: 0, ids: list)
        let y = history.incomingMessageStatsInIndices(peer, namespace: 0, indices: list.map(index))
        return [x.0,x.1,y.0,y.1] as [Any]
    case "counts":
        let lo = index(n(1)), hi = index(n(2))
        let a = history.incomingMessageCountInRange(peer, namespace: 0, fromIndex: lo, toIndex: hi)
        let b = history.outgoingMessageCountInRange(peer, namespace: 0, fromIndex: lo, toIndex: hi)
        let c = ids.incomingMessageCountInRange(peer, namespace: 0, minId: lo.id.id, maxId: hi.id.id)
        return [a.0,a.1,a.2.map { $0.id },b.map { $0.id },c.0,c.1] as [Any]
    case "count":
        if let custom = custom(4) {
            return history.getMessageCountInRange(peerId: peer, threadId: a[5] as? Int64, namespace: 0,
                customTag: custom, tag: tag(3)!, lowerBound: index(n(1)), upperBound: index(n(2)))
        }
        return history.getMessageCountInRange(peerId: peer, namespace: 0, tag: tag(3),
            lowerBound: index(n(1)), upperBound: index(n(2)))
    case "fetch":
        let ignore = (a[6] as? [Int32]).map { $0[0]...$0[1] }
        let list = history.fetch(peerId: peer, namespace: 0, tag: tag(3), customTag: custom(4), threadId: a[5] as? Int64,
            from: index(n(1)), includeFrom: true, to: index(n(2)), ignoreMessagesInTimestampRange: ignore,
            ignoreMessageIds: Set((a[7] as! [Int32]).map(id)), limit: a[8] as! Int)
        return list.map { $0.id.id }
    case "album":
        guard let group = history.getMessageGroup(at: index(n(1)), limit: a[2] as! Int) else { return NSNull() }
        return group.map { $0.id.id }
    case "same":
        return history.getMessage(index(n(1)))!.groupInfo == history.getMessage(index(n(2)))!.groupInfo
    case "store": tx.storeMediaIfNotPresent(media: GapMedia(a[1] as? Int64))
    case "embedded": return history.embeddedMediaForIndex(index(n(1)), id: mediaId(2))?.id.map { $0.id as Any } ?? NSNull()
    case "move": return tx.updateMedia(mediaId(1), update: (a[2] as? Int64).map { GapMedia($0) }).map { $0.id.id }.sorted()
    case "media":
        return media.debugList().map { item -> [Any] in
            switch item {
            case let .Direct(m, count): return ["direct",m.id!.id,count]
            case let .MessageReference(i): return ["reference",i.id.id,i.timestamp]
            }
        }
    case "resolve":
        let key = mediaId(1)
        return [media.exists(id: key),media.get(key, embedded: { _, _ in nil })?.1.id?.id as Any,tx.getMedia(key)?.id?.id as Any] as [Any]
    case "search": return tx.searchMessages(peerId: peer, query: a[1] as! String, tags: nil).map { $0.id.id }.sorted()
    case "links":
        tx.updatePeersInternal([FixturePeer(id: peer, title: "owner", associatedPeerId: PeerId(30))] +
            [30,31,32,33,34].map { FixturePeer(id: PeerId(Int64($0)), title: "peer") }) { _, new in new }
        tx.setStory(id: StoryId(peerId: PeerId(31), id: 1), value: CodableEntry(data: bytes("ac")))
        tx.setStory(id: StoryId(peerId: PeerId(32), id: 2), value: CodableEntry(data: bytes("bd")))
    case "render":
        let original = tx.getMessage(id(n(1)))!
        let rendered = history.renderMessagePeers(original, peerTable: gapStore.peerTable)
        return [rendered.peers.map { $0.0.toInt64() }.sorted(), original.associatedStories.values.map { hex($0.data) }.sorted()] as [Any]
    default: fatalError("unknown message table operation")
    }
    return nil
}

func messagegapsProbe(_ op: [Any]) -> [Any] {
    _ = GapMedia.register
    let peer = PeerId(namespace: ._internalFromInt32Value(op[1] as! Int32), id: ._internalFromInt64Value(105))
    return first(gapStore.transaction { tx in op.dropFirst(2).compactMap { gapAction(tx, peer, $0 as! [Any]) } })
}
