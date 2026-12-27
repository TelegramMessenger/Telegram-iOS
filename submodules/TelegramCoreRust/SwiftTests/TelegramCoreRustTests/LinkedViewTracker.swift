#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedTrackerFields = [String: Any]

private func linkedTrackerRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedTrackerField<T>(_ input: LinkedTrackerFields, _ key: String) throws -> T {
    try linkedTrackerRequire(input[key] as? T)
}

private func linkedTrackerOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedTrackerPeer(_ input: LinkedTrackerFields, _ field: String = "peer") throws -> PeerId {
    PeerId(try linkedTrackerField(input, field) as Int64)
}

private func linkedTrackerId(_ input: LinkedTrackerFields) throws -> MessageId {
    MessageId(peerId: try linkedTrackerPeer(input), namespace: try linkedTrackerField(input, "namespace"), id: try linkedTrackerField(input, "id"))
}

private func linkedTrackerIdValue(_ id: MessageId) -> LinkedTrackerFields {
    ["peer": id.peerId.toInt64(), "namespace": id.namespace, "id": id.id]
}

private func linkedTrackerIds(_ input: LinkedTrackerFields, _ key: String = "ids") throws -> [MessageId] {
    let ids: [LinkedTrackerFields] = try linkedTrackerField(input, key)
    return try ids.map(linkedTrackerId)
}

private func linkedTrackerPeers(_ input: LinkedTrackerFields) throws -> [PeerId] {
    let ids: [Int64] = try linkedTrackerField(input, "peers")
    return ids.map { PeerId($0) }
}

private func linkedTrackerAttribute<T: MessageAttribute>(_ type: T.Type, _ message: Message) -> T? {
    message.attributes.lazy.compactMap { $0 as? T }.first
}

private func linkedTrackerReaction(_ input: LinkedTrackerFields) throws -> MessageReaction.Reaction {
    if let builtin = input["builtin"] as? String { return .builtin(builtin) }
    if let custom = input["custom"] as? Int64 { return .custom(custom) }
    throw CocoaError(.featureUnsupported)
}

private func linkedTrackerReactionValue(_ value: MessageReaction.Reaction) -> Any {
    switch value {
    case let .builtin(text): return ["builtin": text]
    case let .custom(id): return ["custom": id]
    case .stars: return "stars"
    }
}

private func linkedTrackerAttributes(_ inputs: [LinkedTrackerFields]) throws -> [MessageAttribute] {
    try inputs.map { input in
        switch input["kind"] as? String {
        case "views":
            return ViewCountMessageAttribute(count: try linkedTrackerField(input, "count"))
        case "forwards":
            return ForwardCountMessageAttribute(count: try linkedTrackerField(input, "count"))
        case "thread":
            return ReplyThreadMessageAttribute(count: try linkedTrackerField(input, "count"), latestUsers: try linkedTrackerPeers(input),
                commentsPeerId: (input["comments"] as? Int64).map { PeerId($0) }, maxMessageId: input["max"] as? Int32, maxReadMessageId: input["read"] as? Int32)
        case "shortcut":
            return OutgoingQuickReplyMessageAttribute(shortcut: try linkedTrackerField(input, "text"))
        case "reactions":
            let entries: [LinkedTrackerFields] = try linkedTrackerField(input, "reactions")
            let peers: [LinkedTrackerFields] = try linkedTrackerField(input, "recent")
            let reactions = try entries.map { entry in
                MessageReaction(value: try linkedTrackerReaction(entry), count: try linkedTrackerField(entry, "count"), chosenOrder: entry["chosen"] as? Int)
            }
            let recent = try peers.map { entry in
                ReactionsMessageAttribute.RecentPeer(value: try linkedTrackerReaction(entry), isLarge: try linkedTrackerField(entry, "large"),
                    isUnseen: try linkedTrackerField(entry, "unseen"), isMy: try linkedTrackerField(entry, "my"),
                    peerId: try linkedTrackerPeer(entry), timestamp: entry["timestamp"] as? Int32)
            }
            return ReactionsMessageAttribute(canViewList: try linkedTrackerField(input, "canView"), isTags: try linkedTrackerField(input, "isTags"),
                reactions: reactions, recentPeers: recent, topPeers: [])
        default: throw CocoaError(.featureUnsupported)
        }
    }
}

private func linkedTrackerMedia(_ input: LinkedTrackerFields) throws -> Media {
    switch input["kind"] as? String {
    case "unsupported": return TelegramMediaUnsupported()
    case "poll":
        let results = TelegramMediaPollResults(voters: [], totalVoters: input["total"] as? Int32, recentVoters: [], solution: nil,
            hasUnseenVotes: input["unseen"] as? Bool, canViewStats: try linkedTrackerField(input, "canView"))
        let publicity: Bool = try linkedTrackerField(input, "public")
        return TelegramMediaPoll(pollId: MediaId(namespace: try linkedTrackerField(input, "namespace"), id: try linkedTrackerField(input, "id")),
            publicity: publicity ? .public : .anonymous, kind: .poll(multipleAnswers: try linkedTrackerField(input, "multiple")),
            text: try linkedTrackerField(input, "text"), textEntities: [], options: [], correctAnswers: nil, results: results,
            isClosed: try linkedTrackerField(input, "closed"), deadlineTimeout: nil, deadlineDate: nil, pollHash: try linkedTrackerField(input, "hash"))
    case "call":
        return TelegramMediaAction(action: .phoneCall(callId: try linkedTrackerField(input, "id"),
            discardReason: (input["reason"] as? Int32).flatMap(PhoneCallDiscardReason.init(rawValue:)), duration: input["duration"] as? Int32,
            isVideo: try linkedTrackerField(input, "video")))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedTrackerStored(_ input: LinkedTrackerFields) throws -> StoreMessage {
    let id = try linkedTrackerId(linkedTrackerField(input, "message"))
    let attributes = try linkedTrackerAttributes(input["attributes"] as? [LinkedTrackerFields] ?? [])
    let media = try (input["media"] as? [LinkedTrackerFields] ?? []).map(linkedTrackerMedia)
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: input["thread"] as? Int64,
        timestamp: try linkedTrackerField(input, "timestamp"), flags: .init(rawValue: try linkedTrackerField(input, "flags")),
        tags: [], globalTags: .init(rawValue: try linkedTrackerField(input, "global")), localTags: [], forwardInfo: nil,
        authorId: try linkedTrackerPeer(input, "author"), text: try linkedTrackerField(input, "text"), attributes: attributes, media: media)
}

private func linkedTrackerRow(_ message: Message, fields: [String]) throws -> LinkedTrackerFields {
    var output: LinkedTrackerFields = [:]
    for field in fields {
        switch field {
        case "text": output[field] = message.text
        case "mediaCount": output[field] = message.media.count
        case "version": output[field] = message.stableVersion
        case "views": output[field] = message.attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }
        case "forwards": output[field] = message.attributes.compactMap { ($0 as? ForwardCountMessageAttribute)?.count }
        case "thread":
            output[field] = message.attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.map {
                ["count": $0.count, "peers": $0.latestUsers.map { $0.toInt64() }, "comments": linkedTrackerOptional($0.commentsPeerId?.toInt64()),
                 "max": linkedTrackerOptional($0.maxMessageId), "read": linkedTrackerOptional($0.maxReadMessageId)] as LinkedTrackerFields
            }
        case "reactions":
            output[field] = message.attributes.compactMap { $0 as? ReactionsMessageAttribute }.map { value -> LinkedTrackerFields in
                ["canView": value.canViewList, "unseen": value.hasUnseen,
                 "counts": value.reactions.map { ["value": linkedTrackerReactionValue($0.value), "count": $0.count, "chosen": linkedTrackerOptional($0.chosenOrder)] as LinkedTrackerFields },
                 "recent": value.recentPeers.map { ["peer": $0.peerId.toInt64(), "unseen": $0.isUnseen] as LinkedTrackerFields }]
            }
        case "poll":
            let poll = message.media.compactMap { $0 as? TelegramMediaPoll }.first
            output[field] = linkedTrackerOptional(poll.map { ["total": linkedTrackerOptional($0.results.totalVoters),
                "unseen": linkedTrackerOptional($0.results.hasUnseenVotes)] as LinkedTrackerFields })
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return output
}

private func linkedTrackerWait<T>(_ read: () throws -> T, until ready: (T) -> Bool) throws -> T {
    let deadline = Date().addingTimeInterval(4)
    var value = try read()
    while !ready(value), Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        value = try read()
    }
    return value
}

private func linkedTrackerWaitRow(_ account: Account, id: MessageId, when: LinkedTrackerFields, host: OfflineAccountCase) throws -> Message? {
    try host.first(account.postbox.messageView(id) |> filter { view in
        guard let message = view.message else { return false }
        if let text = when["text"] as? String, message.text != text { return false }
        if let views = when["views"] as? Int, linkedTrackerAttribute(ViewCountMessageAttribute.self, message)?.count != views { return false }
        if let replies = when["replies"] as? Int32, linkedTrackerAttribute(ReplyThreadMessageAttribute.self, message)?.count != replies { return false }
        if let count = when["reactions"] as? Int32, linkedTrackerAttribute(ReactionsMessageAttribute.self, message)?.reactions.first?.count != count { return false }
        if let unseen = when["unseen"] as? Bool, linkedTrackerAttribute(ReactionsMessageAttribute.self, message)?.hasUnseen != unseen { return false }
        return true
    }).message
}

private func linkedTrackerReplyInfo(_ info: AccountViewTracker.UpdatedMessageReplyInfo) -> LinkedTrackerFields {
    ["comments": info.commentsPeerId.toInt64(), "read": linkedTrackerOptional(info.maxReadIncomingMessageId.map(linkedTrackerIdValue)),
     "max": linkedTrackerOptional(info.maxMessageId.map(linkedTrackerIdValue))]
}

private func linkedTrackerView(_ view: MessageHistoryView, flags: [String]) -> LinkedTrackerFields {
    var value: LinkedTrackerFields = ["ids": view.entries.map { linkedTrackerIdValue($0.message.id) }]
    if flags.contains("earlierHole") { value["earlierHole"] = view.holeEarlier }
    if flags.contains("laterHole") { value["laterHole"] = view.holeLater }
    if flags.contains("loading") { value["loading"] = view.isLoading }
    return value
}

private func linkedTrackerAnchor(_ value: Any?) throws -> MessageHistoryAnchorIndex {
    if let bound = value as? String {
        switch bound {
        case "lower": return .lowerBound
        case "upper": return .upperBound
        default: throw CocoaError(.featureUnsupported)
        }
    }
    let fields = try linkedTrackerRequire(value as? LinkedTrackerFields)
    let id = try linkedTrackerId(linkedTrackerField(fields, "message"))
    return .message(MessageIndex(id: id, timestamp: try linkedTrackerField(fields, "timestamp")))
}

private func linkedTrackerViewCall(_ operation: String, _ action: LinkedTrackerFields, tracker: AccountViewTracker, host: OfflineAccountCase) throws -> Any {
    let flags = action["flags"] as? [String] ?? []
    switch operation {
    case "welcomeView":
        return try linkedTrackerView(host.first(tracker.welcomeMessagesViewForLocation(peerId: linkedTrackerPeer(action))).0, flags: flags)
    case "quickView":
        return try linkedTrackerView(host.first(tracker.quickReplyMessagesViewForLocation(quickReplyId: linkedTrackerField(action, "shortcutId"))).0, flags: flags)
    case "pendingQuickView":
        return try linkedTrackerView(host.first(tracker.pendingQuickReplyMessagesViewForLocation(shortcut: linkedTrackerField(action, "shortcut"))).0, flags: flags)
    default: break
    }
    let location = ChatLocationInput.peer(peerId: try linkedTrackerPeer(action), threadId: action["thread"] as? Int64)
    if operation == "scheduledView" { return try linkedTrackerView(host.first(tracker.scheduledMessagesViewForLocation(location)).0, flags: flags) }
    let count: Int = try linkedTrackerField(action, "count")
    let trackHoles: Bool = try linkedTrackerField(action, "trackHoles")
    let ignored = Set(try (action["ignore"] as? [LinkedTrackerFields] ?? []).map(linkedTrackerId))
    let view: MessageHistoryView
    switch operation {
    case "interestView":
        view = try host.first(tracker.aroundMessageOfInterestHistoryViewForLocation(location, ignoreMessageIds: ignored, count: count, trackHoles: trackHoles)).0
    case "idView":
        let id = try linkedTrackerId(linkedTrackerField(action, "message"))
        view = try host.first(tracker.aroundIdMessageHistoryViewForLocation(location, ignoreMessageIds: ignored, count: count, trackHoles: trackHoles,
            ignoreRelatedChats: linkedTrackerField(action, "ignoreRelated"), messageId: id)).0
    case "anchorView":
        let anchor = try linkedTrackerAnchor(action["anchor"])
        view = try host.first(tracker.aroundMessageHistoryViewForLocation(location, ignoreMessageIds: ignored, index: anchor, anchorIndex: anchor,
            count: count, trackHoles: trackHoles, clipHoles: linkedTrackerField(action, "clipHoles"), fixedCombinedReadStates: nil)).0
    default: throw CocoaError(.featureUnsupported)
    }
    return linkedTrackerView(view, flags: flags)
}

private func linkedTrackerCache(_ operation: String, _ action: LinkedTrackerFields, account: Account, host: OfflineAccountCase) throws -> Any {
    let peers = try linkedTrackerPeers(action)
    let ready = (action["waitPeer"] as? Int64).map { PeerId($0) }
    switch operation {
    case "contacts":
        let values = try linkedTrackerWait({
            try host.first(account.postbox.transaction { transaction in
                peers.map { transaction.getPeerCachedData(peerId: $0) as? CachedUserData }
            })
        }, until: { values in ready.flatMap { peers.firstIndex(of: $0) }.map { values[$0] != nil } ?? true })
        return values.map { linkedTrackerOptional($0.map { user -> LinkedTrackerFields in
            ["flags": user.flags.rawValue, "paid": linkedTrackerOptional(user.sendPaidMessageStars.map { ["value": $0.value, "nanos": $0.nanos] as LinkedTrackerFields })]
        }) }
    case "stories":
        let values = try linkedTrackerWait({
            try host.first(account.postbox.transaction { transaction in peers.map { transaction.getPeerStoryStats(peerId: $0) } })
        }, until: { values in ready.flatMap { peers.firstIndex(of: $0) }.map { values[$0] != nil } ?? true })
        return values.map { linkedTrackerOptional($0.map { stats -> LinkedTrackerFields in
            ["total": stats.totalCount, "unseen": stats.unseenCount, "close": stats.hasUnseenCloseFriends, "live": stats.hasLiveItems]
        }) }
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedViewTracker(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let users: [Int64] = try linkedTrackerField(input, "users")
    let replies: [String: [Any]] = try linkedTrackerField(input, "replies")
    let methods: [String] = try linkedTrackerField(input, "methods")
    let actions: [LinkedTrackerFields] = try linkedTrackerField(input, "actions")
    var result: LinkedTrackerFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(users, in: account)
        let tracker = try linkedTrackerRequire(account.viewTracker)
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try linkedTrackerRequire(value as? [UInt8])))
            })
        }
        var owners: [String: Disposable] = [:]
        defer { for owner in owners.values { owner.dispose() } }
        let trace: [Any] = try actions.map { action in
            let operation: String = try linkedTrackerField(action, "op")
            func messageId() throws -> MessageId {
                try linkedTrackerId(linkedTrackerField(action, "message"))
            }
            switch operation {
            case "seed", "callSeed":
                let rows: [LinkedTrackerFields] = try linkedTrackerField(action, "rows")
                let records = try rows.map(linkedTrackerStored)
                if operation == "callSeed" {
                    let tags: UInt32 = try linkedTrackerField(action, "tags")
                    return try host.terminal(account.postbox.transaction {
                        $0.replaceGlobalMessageTagsHole(globalTags: .init(rawValue: tags), index: .absoluteUpperBound(), with: nil, messages: records)
                    })
                }
                return try host.terminal(account.postbox.transaction { $0.addMessages(records, location: .UpperHistoryBlock) })
            case "row":
                let id = try messageId()
                let fields: [String] = try linkedTrackerField(action, "fields")
                let row: Message?
                if let when = action["when"] as? LinkedTrackerFields {
                    row = try linkedTrackerWaitRow(account, id: id, when: when, host: host)
                } else {
                    row = try host.first(account.postbox.transaction { $0.getMessage(id) })
                }
                return try linkedTrackerOptional(row.map { try linkedTrackerRow($0, fields: fields) })
            case "updateViews":
                try tracker.updateViewCountForMessageIds(messageIds: Set(linkedTrackerIds(action)), clientId: linkedTrackerField(action, "client"))
                return NSNull()
            case "replyInfo":
                let id = try messageId()
                let present = action["wait"] as? Bool ?? false
                let info = try linkedTrackerWait({ try host.first(tracker.replyInfoForMessageId(id)) }, until: { !present || $0 != nil })
                return linkedTrackerOptional(info.map(linkedTrackerReplyInfo))
            case "advanceReply":
                try tracker.applyMaxReadIncomingMessageIdForReplyInfo(id: messageId(), maxReadIncomingMessageId: linkedTrackerId(linkedTrackerField(action, "read")))
                return NSNull()
            case "replaceReply":
                let info = AccountViewTracker.UpdatedMessageReplyInfo(timestamp: try linkedTrackerField(action, "timestamp"),
                    commentsPeerId: try linkedTrackerPeer(action, "comments"),
                    maxReadIncomingMessageId: try (action["read"] as? LinkedTrackerFields).map(linkedTrackerId),
                    maxMessageId: try (action["max"] as? LinkedTrackerFields).map(linkedTrackerId))
                try tracker.updateReplyInfoForMessageId(messageId(), info: info)
                return NSNull()
            case "refreshReactions":
                return try host.terminal(_internal_refreshMessageReactions(account: account, peerId: linkedTrackerPeer(action), messageIds: linkedTrackerIds(action)))
            case "updateReactions":
                try tracker.updateReactionsForMessageIds(messageIds: Set(linkedTrackerIds(action)), force: linkedTrackerField(action, "force"))
                return NSNull()
            case "seedFlags":
                let peers = try linkedTrackerPeers(action)
                let flags: Int32 = try linkedTrackerField(action, "flags")
                return try host.terminal(account.postbox.transaction {
                    $0.updatePeerCachedData(peerIds: Set(peers)) { _, _ in CachedUserData().withUpdatedFlags(.init(rawValue: flags)) }
                })
            case "seedStories":
                let peer = try linkedTrackerPeer(action)
                let maxId: Int32 = try linkedTrackerField(action, "max")
                let live: Bool = try linkedTrackerField(action, "live")
                return try host.terminal(account.postbox.transaction { $0.setStoryItemsInexactMaxId(peerId: peer, id: maxId, hasLiveItems: live) })
            case "refreshContacts":
                try tracker.refreshCanSendMessagesForPeerIds(peerIds: linkedTrackerPeers(action))
                return NSNull()
            case "refreshStories":
                try tracker.refreshStoryStatsForPeerIds(peerIds: linkedTrackerPeers(action))
                return NSNull()
            case "contacts", "stories":
                return try linkedTrackerCache(operation, action, account: account, host: host)
            case "markSeen":
                try tracker.updateMarkReactionsAndVotesSeenForMessageIds(messageIds: Set(linkedTrackerIds(action)))
                return NSNull()
            case "pending":
                let ids = try linkedTrackerIds(action)
                return try host.first(account.postbox.transaction { transaction in
                    ids.map { transaction.getPendingMessageAction(type: .readReactionOrPollVote, id: $0) is ReadReactionAction }
                })
            case "unsupported":
                let targets: [LinkedTrackerFields] = try linkedTrackerField(action, "targets")
                try tracker.updateUnsupportedMediaForMessageIds(messageIds: Set(targets.map {
                    MessageAndThreadId(messageId: try linkedTrackerId(linkedTrackerField($0, "message")), threadId: $0["thread"] as? Int64)
                }))
                return NSNull()
            case "live":
                try tracker.updateSeenLiveLocationForMessageIds(messageIds: Set(linkedTrackerIds(action)))
                return NSNull()
            case "extended":
                try tracker.updatedExtendedMediaForMessageIds(messageIds: Set(linkedTrackerIds(action)))
                return NSNull()
            case "waitRequests":
                let counts: [String: Int] = try linkedTrackerField(action, "counts")
                _ = try host.first(tracker.replyInfoForMessageId(messageId()))
                return try linkedTrackerWait({
                    Dictionary(uniqueKeysWithValues: counts.keys.map { ($0, engine.payloads($0).count) })
                }, until: { seen in counts.allSatisfy { seen[$0.key, default: 0] >= $0.value } })
            case "scheduledView", "welcomeView", "quickView", "pendingQuickView", "interestView", "idView", "anchorView":
                return try linkedTrackerViewCall(operation, action, tracker: tracker, host: host)
            case "closeHistory":
                let peer = try linkedTrackerPeer(action)
                let lo: Int32 = try linkedTrackerField(action, "lo")
                let hi: Int32 = try linkedTrackerField(action, "hi")
                let namespace: Int32 = try linkedTrackerField(action, "namespace")
                let thread = action["thread"] as? Int64
                return try host.terminal(account.postbox.transaction {
                    $0.closeHistoryRange(peerId: peer, threadId: thread, namespace: namespace, space: .everywhere, range: lo...hi)
                })
            case "peerView":
                let peer = try linkedTrackerPeer(action)
                let view = try host.first(tracker.peerView(peer))
                return ["peer": view.peerId.toInt64(), "firstName": linkedTrackerOptional((view.peers[peer] as? TelegramUser)?.firstName)] as LinkedTrackerFields
            case "unseen":
                let counts = try host.first(tracker.unseenPersonalMessagesAndReactionCount(peerId: linkedTrackerPeer(action), threadId: action["thread"] as? Int64))
                return ["mentions": counts.mentionCount, "reactions": counts.reactionCount, "votes": counts.pollVoteCount] as LinkedTrackerFields
            case "calls":
                let missed: Bool = try linkedTrackerField(action, "missed")
                let type: CallListViewType = missed ? .missed : .all
                let view = try host.first(tracker.callListView(type: type, index: .absoluteUpperBound(), count: linkedTrackerField(action, "count")))
                return view.entries.map { entry -> LinkedTrackerFields in
                    switch entry {
                    case let .message(last, messages): return ["last": last.id.id, "messages": messages.map { $0.id.id }]
                    case let .hole(index): return ["hole": linkedTrackerIdValue(index.id)]
                    }
                }
            case "addHidden":
                let ids: [Int32] = try linkedTrackerField(action, "filters")
                let name: String = try linkedTrackerField(action, "owner")
                owners[name] = tracker.addHiddenChatListFilterIds(ids)
                return NSNull()
            case "disposeHidden":
                let name: String = try linkedTrackerField(action, "owner")
                owners.removeValue(forKey: name)?.dispose()
                return NSNull()
            case "hidden":
                let absent = Set(action["absent"] as? [Int32] ?? [])
                return try host.first(tracker.hiddenChatListFilterIds |> filter { $0.isDisjoint(with: absent) }).sorted()
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { method in (method, engine.payloads(method).map { Array($0) }) })
    }
    return result
}
#endif
