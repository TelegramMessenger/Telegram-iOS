#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedSparseFields = [String: Any]

private func linkedSparseField<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedSparseOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedSparsePeer(_ value: Any?) throws -> PeerId {
    let packed: Int64 = try linkedSparseField(value)
    return PeerId(packed)
}

private func linkedSparseMessageId(_ fields: LinkedSparseFields) throws -> MessageId {
    try MessageId(peerId: linkedSparsePeer(fields["peer"]), namespace: linkedSparseField(fields["namespace"]),
        id: linkedSparseField(fields["id"]))
}

private func linkedSparseIdValue(_ id: MessageId) -> [Any] {
    [id.peerId.toInt64(), id.namespace, id.id]
}

private func linkedSparseTags(_ value: Any?) throws -> MessageTags {
    try MessageTags(rawValue: linkedSparseField(value))
}

private func linkedSparseSeedPeer(_ fields: LinkedSparseFields) throws -> Peer {
    let kind: String = try linkedSparseField(fields["kind"])
    let id = try linkedSparsePeer(fields["id"])
    switch kind {
    case "channel":
        return try TelegramChannel(id: id, accessHash: .personal(linkedSparseField(fields["hash"])),
            title: linkedSparseField(fields["title"]), username: nil, photo: [],
            creationDate: linkedSparseField(fields["date"]), version: linkedSparseField(fields["version"]),
            participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case "group":
        return try TelegramGroup(id: id, title: linkedSparseField(fields["title"]), photo: [],
            participantCount: linkedSparseField(fields["count"]), role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: linkedSparseField(fields["date"]),
            version: linkedSparseField(fields["version"]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private struct LinkedSparseHistoryRange {
    let peer: PeerId
    let thread: Int64?
    let namespace: Int32
    let tags: MessageTags
    let range: ClosedRange<Int32>

    init(_ fields: LinkedSparseFields) throws {
        let min: Int32 = try linkedSparseField(fields["from"])
        let max: Int32 = try linkedSparseField(fields["through"])
        guard min <= max else { throw CocoaError(.fileReadCorruptFile) }
        self.peer = try linkedSparsePeer(fields["peer"])
        self.thread = fields["thread"] as? Int64
        self.namespace = try linkedSparseField(fields["namespace"])
        self.tags = try linkedSparseTags(fields["tags"])
        self.range = min ... max
    }
}

private func linkedSparseAccountState(_ fields: LinkedSparseFields, account: Account) throws -> AuthorizedAccountState {
    let state = try AuthorizedAccountState.State(pts: linkedSparseField(fields["pts"]), qts: linkedSparseField(fields["qts"]),
        date: linkedSparseField(fields["date"]), seq: linkedSparseField(fields["seq"]))
    return try AuthorizedAccountState(isTestingEnvironment: linkedSparseField(fields["testing"]),
        masterDatacenterId: linkedSparseField(fields["dc"]), peerId: account.peerId, state: state, invalidatedChannels: [])
}

private func linkedSparseDirection(_ value: Any?) throws -> SparseMessageList.LoadHoleDirection {
    let kind: String = try linkedSparseField(value)
    switch kind {
    case "earlier": return .earlier
    case "later": return .later
    case "around": return .around
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedSparseCalendarState(_ calendar: SparseMessageCalendar, when fields: LinkedSparseFields, host: OfflineAccountCase) throws -> LinkedSparseFields {
    let minimum = fields["minimumPresent"] as? Bool
    let day = fields["day"] as? Int32
    let more = fields["more"] as? Bool
    let state = try host.first(calendar.state |> filter { state in
        (minimum.map { $0 == (state.minTimestamp != nil) } ?? true)
            && (day.map { state.messagesByDay[$0] != nil } ?? true)
            && (more.map { state.hasMore == $0 } ?? true)
    })
    let days = state.messagesByDay.sorted { $0.key < $1.key }.map { day, entry in
        [day, entry.count, linkedSparseIdValue(entry.message.id), entry.message.timestamp] as [Any]
    }
    return ["minimum": linkedSparseOptional(state.minTimestamp), "more": state.hasMore, "days": days]
}

private func linkedSparseListState(_ list: SparseMessageList, when fields: LinkedSparseFields, host: OfflineAccountCase) throws -> LinkedSparseFields {
    let total = fields["total"] as? Int
    let count = fields["items"] as? Int
    let loading = fields["loading"] as? Bool
    let state = try host.first(list.state |> filter { state in
        (total.map { $0 == state.totalCount } ?? true)
            && (count.map { $0 == state.items.count } ?? true)
            && (loading.map { $0 == state.isLoading } ?? true)
    })
    let items = state.items.map { item -> [Any] in
        switch item.content {
        case let .placeholder(id, timestamp):
            return [item.index, "placeholder", linkedSparseIdValue(id), timestamp]
        case let .message(message, _):
            return [item.index, "message", linkedSparseIdValue(message.id), message.timestamp, message.text]
        }
    }
    return ["total": state.totalCount, "loading": state.isLoading, "items": items]
}

private func linkedSparseReply(_ value: Any?) throws -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    let bytes: [UInt8] = try linkedSparseField(value)
    return .value(Data(bytes))
}

private func linkedSparsePayloads(_ engine: ScriptedEngine, methods: [String]) -> [String: [[UInt8]]] {
    Dictionary(uniqueKeysWithValues: methods.map { method in (method, engine.payloads(method).map { Array($0) }) })
}

func observeLinkedSparseLists(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: LinkedSparseFields = [:]
    try host.withAccount { account, engine in
        let users: [Int64] = try linkedSparseField(input["users"])
        try host.seedUsers(users, in: account)
        let peerFields: [LinkedSparseFields] = try linkedSparseField(input["peers"])
        let peers = try peerFields.map(linkedSparseSeedPeer)
        let migrationFields: [LinkedSparseFields] = try linkedSparseField(input["migrations"])
        let migrations = try migrationFields.map { fields in
            try (linkedSparsePeer(fields["peer"]), ChannelMigrationReference(maxMessageId: linkedSparseMessageId(linkedSparseField(fields["reference"]))))
        }
        let rangeFields: [LinkedSparseFields] = try linkedSparseField(input["close"])
        let closedRanges = try rangeFields.map(LinkedSparseHistoryRange.init)
        let state = try (input["state"] as? LinkedSparseFields).map { try linkedSparseAccountState($0, account: account) }
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated })
            for (peer, reference) in migrations {
                tx.updatePeerCachedData(peerIds: [peer]) { _, current in
                    ((current as? CachedChannelData) ?? CachedChannelData()).withUpdatedMigrationReference(reference)
                }
            }
            for closed in closedRanges {
                tx.closeHistoryRange(peerId: closed.peer, threadId: closed.thread, namespace: closed.namespace,
                    space: .tag(closed.tags), range: closed.range)
            }
            if let state { tx.setState(state) }
        })
        let replies: [String: [Any]] = try linkedSparseField(input["replies"])
        for (method, script) in replies {
            engine.enqueue(method, try script.map { try linkedSparseReply($0) })
        }
        let routes: [String: LinkedSparseFields] = try linkedSparseField(input["routes"])
        for (method, script) in routes {
            let entries: [LinkedSparseFields] = try linkedSparseField(script["entries"])
            let matches = try Dictionary(uniqueKeysWithValues: entries.map { entry in
                let request: [UInt8] = try linkedSparseField(entry["request"])
                return (Data(request), try linkedSparseReply(entry["reply"]))
            })
            let fallback = try linkedSparseReply(script["fallback"])
            engine.route(method) { matches[$0] ?? fallback }
        }
        let actions: [LinkedSparseFields] = try linkedSparseField(input["actions"])
        let methods: [String] = try linkedSparseField(input["methods"])
        let messages = TelegramEngine(account: account).messages
        var activeCalendar: SparseMessageCalendar?
        var activeList: SparseMessageList?
        var trace: [Any] = []
        for action in actions {
            let op: String = try linkedSparseField(action["op"])
            let observation: Any
            switch op {
            case "calendar":
                activeCalendar = try messages.sparseMessageCalendar(peerId: linkedSparsePeer(action["peer"]),
                    threadId: action["thread"] as? Int64, tag: linkedSparseTags(action["tags"]), displayMedia: linkedSparseField(action["display"]))
                observation = NSNull()
            case "calendarMore":
                let calendar: SparseMessageCalendar = try linkedSparseField(activeCalendar)
                calendar.loadMore()
                observation = NSNull()
            case "calendarLoading":
                let calendar: SparseMessageCalendar = try linkedSparseField(activeCalendar)
                let desired = action["value"] as? Bool
                observation = try host.first(calendar.isLoadingMore |> filter { desired == nil || desired == $0 })
            case "calendarState":
                let calendar: SparseMessageCalendar = try linkedSparseField(activeCalendar)
                observation = try linkedSparseCalendarState(calendar, when: action["when"] as? LinkedSparseFields ?? [:], host: host)
            case "calendarClear":
                let calendar: SparseMessageCalendar = try linkedSparseField(activeCalendar)
                let min: Int32 = try linkedSparseField(action["from"])
                let max: Int32 = try linkedSparseField(action["through"])
                let raw: Int32 = try linkedSparseField(action["type"])
                guard let type = InteractiveHistoryClearingType(rawValue: raw) else { throw CocoaError(.fileReadCorruptFile) }
                observation = try host.terminal(Signal<Never, NoError> { subscriber in
                    calendar.removeMessagesInRange(minTimestamp: min, maxTimestamp: max, type: type) { subscriber.putCompletion() }
                })
            case "list":
                let focus = try (action["focus"] as? LinkedSparseFields).map {
                    try MessageIndex(id: linkedSparseMessageId($0), timestamp: linkedSparseField($0["date"]))
                }
                activeList = try messages.sparseMessageList(peerId: linkedSparsePeer(action["peer"]),
                    threadId: action["thread"] as? Int64, tag: linkedSparseTags(action["tags"]), initialMessageIndex: focus)
                observation = NSNull()
            case "listState":
                let list: SparseMessageList = try linkedSparseField(activeList)
                observation = try linkedSparseListState(list, when: action["when"] as? LinkedSparseFields ?? [:], host: host)
            case "listMore":
                let list: SparseMessageList = try linkedSparseField(activeList)
                list.loadMoreFromTopSection()
                observation = NSNull()
            case "fill":
                let list: SparseMessageList = try linkedSparseField(activeList)
                let id = try linkedSparseMessageId(linkedSparseField(action["anchor"]))
                let direction = try linkedSparseDirection(action["direction"])
                observation = try host.terminal(Signal<Never, NoError> { subscriber in
                    list.loadHole(anchor: id, direction: direction) { subscriber.putCompletion() }
                    return EmptyDisposable
                })
            case "removeMigration":
                let id = try linkedSparsePeer(action["peer"])
                observation = try host.terminal(account.postbox.transaction { tx in
                    tx.updatePeerCachedData(peerIds: [id]) { _, current in
                        (current as? CachedChannelData)?.withUpdatedMigrationReference(nil)
                    }
                })
            case "delete":
                let ids: [LinkedSparseFields] = try linkedSparseField(action["ids"])
                let parsed = try ids.map(linkedSparseMessageId)
                observation = try host.terminal(account.postbox.transaction { tx in
                    tx.deleteMessages(parsed, forEachMedia: nil)
                })
            case "messages":
                let ids: [LinkedSparseFields] = try linkedSparseField(action["ids"])
                let parsed = try ids.map(linkedSparseMessageId)
                let tags = try linkedSparseTags(action["tags"])
                observation = try host.first(account.postbox.transaction { tx in
                    parsed.compactMap(tx.getMessage).map { message in
                        [linkedSparseIdValue(message.id), message.timestamp, message.text, message.tags.contains(tags)] as [Any]
                    }
                })
            case "payloads":
                observation = linkedSparsePayloads(engine, methods: try linkedSparseField(action["methods"]))
            default:
                throw CocoaError(.featureUnsupported)
            }
            trace.append(observation)
        }
        result = ["trace": trace, "payloads": linkedSparsePayloads(engine, methods: methods)]
    }
    return result
}
#endif
