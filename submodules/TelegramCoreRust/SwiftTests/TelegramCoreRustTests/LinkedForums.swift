#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private struct LinkedForumWideInt: Decodable {
    let value: Int64

    init(from decoder: Decoder) throws {
        let string = try decoder.singleValueContainer().decode(String.self)
        guard let value = Int64(string) else { throw CocoaError(.coderReadCorrupt) }
        self.value = value
    }
}

private struct LinkedForumChannel: Decodable {
    let id: Int64
    let accessHash: Int64
    let title: String
    let creationDate: Int32
    let version: Int32
    let flags: Int32
    let groupFlags: Int32
    let participationStatus: Int32

    var channel: TelegramChannel {
        TelegramChannel(
            id: PeerId(id), accessHash: .personal(accessHash), title: title, username: nil, photo: [],
            creationDate: creationDate, version: version, participationStatus: .init(rawValue: participationStatus),
            info: .group(.init(flags: .init(rawValue: groupFlags))),
            flags: .init(rawValue: flags), restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
    }
}

private struct LinkedForumTopic: Decodable {
    let peer: Int64
    let thread: Int64
    let messageId: Int32
    let messageNamespace: Int32
    let messageFlags: UInt32
    let messageTimestamp: Int32
    let messageText: String
    let creationDate: Int32
    let author: Int64
    let isOwnedByMe: Bool
    let title: String
    let icon: LinkedForumWideInt?
    let iconColor: Int32
    let incomingUnreadCount: Int32
    let isMarkedUnread: Bool
    let maxIncomingReadId: Int32
    let maxKnownMessageId: Int32
    let maxOutgoingReadId: Int32
    let isClosed: Bool
    let isHidden: Bool
    let isMessageFeeRemoved: Bool

    var data: MessageHistoryThreadData {
        MessageHistoryThreadData(
            creationDate: creationDate, isOwnedByMe: isOwnedByMe, author: PeerId(author),
            info: .init(title: title, icon: icon?.value, iconColor: iconColor),
            incomingUnreadCount: incomingUnreadCount, isMarkedUnread: isMarkedUnread,
            maxIncomingReadId: maxIncomingReadId, maxKnownMessageId: maxKnownMessageId, maxOutgoingReadId: maxOutgoingReadId,
            isClosed: isClosed, isHidden: isHidden, notificationSettings: .defaultSettings, isMessageFeeRemoved: isMessageFeeRemoved
        )
    }

    var message: StoreMessage {
        StoreMessage(
            id: MessageId(peerId: PeerId(peer), namespace: messageNamespace, id: messageId),
            customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread,
            timestamp: messageTimestamp, flags: .init(rawValue: messageFlags), tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: nil, text: messageText, attributes: [], media: []
        )
    }
}

private struct LinkedForumPinSeed: Decodable {
    let peer: Int64
    let order: [LinkedForumWideInt]
}

private struct LinkedForumIndex: Decodable {
    let timestamp: Int32
    let thread: Int64
    let message: Int32

    var index: StoredPeerThreadCombinedState.Index {
        .init(timestamp: timestamp, threadId: thread, messageId: message)
    }
}

private struct LinkedForumReply: Decodable {
    let reply: ScriptedEngine.Reply

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let error = try? value.decode(String.self) {
            reply = .error(error)
        } else {
            reply = .value(Data(try value.decode([UInt8].self)))
        }
    }
}

private struct LinkedForumAction: Decodable {
    let op: String
    let peer: Int64?
    let thread: Int64?
    let threads: [Int64]?
    let title: String?
    let icon: LinkedForumWideInt?
    let enabled: Bool?
    let tabs: Bool?
    let sidebar: Bool?
    let order: [LinkedForumWideInt]?
    let query: String?
    let offset: LinkedForumIndex?
    let limit: Int?
    let page: String?
    let removed: [Int64]?
    let fetchStartedAt: Double?
}

private struct LinkedForumRequest: Decodable {
    let channels: [LinkedForumChannel]
    let users: [Int64]
    let topics: [LinkedForumTopic]
    let pins: [LinkedForumPinSeed]
    let replies: [String: [LinkedForumReply]]
    let methods: [String]
    let actions: [LinkedForumAction]
}

private func linkedForumRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.coderReadCorrupt) }
    return value
}

private func linkedForumJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedForumInfo(_ info: EngineMessageHistoryThread.Info) -> [String: Any] {
    ["title": info.title, "icon": linkedForumJSON(info.icon.map { String($0) }), "iconColor": info.iconColor]
}

private func linkedForumThread(_ data: MessageHistoryThreadData) -> [String: Any] {
    [
        "info": linkedForumInfo(data.info), "author": data.author.toInt64(), "creationDate": data.creationDate,
        "isOwnedByMe": data.isOwnedByMe, "incomingUnreadCount": data.incomingUnreadCount, "isMarkedUnread": data.isMarkedUnread,
        "maxIncomingReadId": data.maxIncomingReadId, "maxOutgoingReadId": data.maxOutgoingReadId, "maxKnownMessageId": data.maxKnownMessageId,
        "isClosed": data.isClosed, "isHidden": data.isHidden, "isMessageFeeRemoved": data.isMessageFeeRemoved
    ]
}

private func linkedForumIndex(_ index: StoredPeerThreadCombinedState.Index) -> [String: Any] {
    ["timestamp": index.timestamp, "thread": index.threadId, "message": index.messageId]
}

private func linkedForumPage(_ page: LoadMessageHistoryThreadsResult) -> [String: Any] {
    let items = page.items.map { item -> [String: Any] in
        [
            "thread": item.threadId, "data": linkedForumJSON(item.data.map(linkedForumThread)),
            "topMessage": item.topMessage, "mentions": item.unreadMentionsCount,
            "reactions": item.unreadReactionsCount, "pollVotes": item.unreadPollVoteCount
        ]
    }
    return [
        "peer": page.peerId.toInt64(), "items": items, "pins": linkedForumJSON(page.pinnedThreadIds),
        "boundary": linkedForumJSON(page.combinedState.validIndexBoundary.map(linkedForumIndex)), "pts": linkedForumJSON(page.pts)
    ]
}

private func linkedForumException(_ item: EngineMessageHistoryThread.NotificationException) -> [String: Any] {
    let mute: [String: Any]
    switch item.notificationSettings.muteState {
    case .default: mute = ["kind": "default"]
    case .unmuted: mute = ["kind": "unmuted"]
    case let .muted(until): mute = ["kind": "muted", "until": until]
    }
    return ["thread": item.threadId, "info": linkedForumInfo(item.info), "mute": mute]
}

private func linkedForumSeed(_ request: LinkedForumRequest, account: Account, host: OfflineAccountCase) throws {
    try host.seedUsers(request.users, in: account)
    let channels = request.channels.map(\.channel)
    let topics = try request.topics.map { topic in
        (topic, try linkedForumRequire(StoredMessageHistoryThreadInfo(topic.data)))
    }
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: channels, update: { _, new in new })
        _ = transaction.addMessages(request.topics.map(\.message), location: .UpperHistoryBlock)
        for (topic, info) in topics {
            transaction.setMessageHistoryThreadInfo(peerId: PeerId(topic.peer), threadId: topic.thread, info: info)
        }
        for seed in request.pins {
            transaction.setPeerPinnedThreads(peerId: PeerId(seed.peer), threadIds: seed.order.map(\.value))
        }
    })
}

private func linkedForumRun(
    _ action: LinkedForumAction,
    pages: inout [String: LoadMessageHistoryThreadsResult],
    account: Account,
    host: OfflineAccountCase
) throws -> Any {
    if action.op == "applyPage" {
        let page = try linkedForumRequire(pages[try linkedForumRequire(action.page)])
        let removed = try linkedForumRequire(action.removed)
        let fetchStartedAt = try linkedForumRequire(action.fetchStartedAt)
        _ = try host.first(account.postbox.transaction { transaction in
            applyLoadMessageHistoryThreadsResultMerging(
                accountPeerId: account.peerId, transaction: transaction, result: page, removed: removed, fetchStartedAt: fetchStartedAt
            )
        })
        return NSNull()
    }
    let peer = PeerId(try linkedForumRequire(action.peer))
    switch action.op {
    case "edit":
        return try host.terminal(_internal_editForumChannelTopic(
            account: account, peerId: peer, threadId: linkedForumRequire(action.thread),
            title: linkedForumRequire(action.title), iconFileId: action.icon?.value
        ))
    case "close":
        return try host.terminal(_internal_setForumChannelTopicClosed(
            account: account, id: peer, threadId: linkedForumRequire(action.thread), isClosed: linkedForumRequire(action.enabled)
        ))
    case "hide":
        return try host.terminal(_internal_setForumChannelTopicHidden(
            account: account, id: peer, threadId: linkedForumRequire(action.thread), isHidden: linkedForumRequire(action.enabled)
        ))
    case "pin":
        return try host.terminal(_internal_setForumChannelPinnedTopics(
            account: account, id: peer, threadIds: linkedForumRequire(action.order).map(\.value)
        ))
    case "mode":
        return try host.terminal(_internal_setChannelForumMode(
            postbox: account.postbox, network: account.network, stateManager: account.stateManager, peerId: peer,
            isForum: linkedForumRequire(action.enabled), displayForumAsTabs: linkedForumRequire(action.tabs),
            displayForumAsSidebar: linkedForumRequire(action.sidebar)
        ))
    case "topics":
        let threads = try linkedForumRequire(action.threads)
        return try host.first(account.postbox.transaction { transaction in
            threads.map { thread in
                linkedForumJSON(storedMessageHistoryThreadData(transaction: transaction, peerId: peer, threadId: thread).map(linkedForumThread))
            }
        })
    case "state":
        return try host.first(account.postbox.transaction { transaction -> [String: Any] in
            [
                "pins": transaction.getPeerPinnedThreads(peerId: peer).map { String($0) },
                "boundary": linkedForumJSON(transaction.getPeerThreadCombinedState(peerId: peer)?.validIndexBoundary.map(linkedForumIndex))
            ]
        })
    case "savedPinBases":
        return try host.first(account.postbox.transaction { transaction -> [[Int64]] in
            var bases: [[Int64]] = []
            transaction.operationLogEnumerateEntries(peerId: peer, tag: OperationLogTags.SynchronizePinnedSavedChats) { entry in
                if let operation = entry.contents as? SynchronizePinnedChatsOperation {
                    bases.append(operation.previousItemIds.map { item in
                        switch item {
                        case let .peer(id): return id.toInt64()
                        }
                    })
                }
                return true
            }
            return bases
        })
    case "page":
        let signal = try _internal_requestMessageHistoryThreads(
            accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: peer,
            query: action.query, iconEmojiId: action.icon?.value, offsetIndex: action.offset?.index, limit: linkedForumRequire(action.limit)
        )
        let page = try host.first(signal
        |> map(Optional.some)
        |> `catch` { _ -> Signal<LoadMessageHistoryThreadsResult?, NoError> in .single(nil) })
        if let name = action.page {
            pages[name] = page
        }
        return linkedForumJSON(page.map(linkedForumPage))
    case "search":
        let matches = try host.first(_internal_searchForumTopics(account: account, peerId: peer, query: action.query, iconEmojiId: action.icon?.value))
        return matches.map { item -> Any in
            linkedForumJSON(item.forumTopicData.map { topic -> [String: Any] in
                ["thread": topic.id, "title": topic.title, "icon": linkedForumJSON(topic.iconFileId.map { String($0) }), "iconColor": topic.iconColor]
            })
        }
    case "exceptions":
        return try host.first(_internal_forumChannelTopicNotificationExceptions(account: account, id: peer)).map(linkedForumException)
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedForums(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let data = try JSONSerialization.data(withJSONObject: input)
    let request = try JSONDecoder().decode(LinkedForumRequest.self, from: data)
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        try linkedForumSeed(request, account: account, host: host)
        for (method, replies) in request.replies {
            engine.enqueue(method, replies.map(\.reply))
        }
        var pages: [String: LoadMessageHistoryThreadsResult] = [:]
        var trace: [Any] = []
        for action in request.actions {
            trace.append(try linkedForumRun(action, pages: &pages, account: account, host: host))
        }
        result["trace"] = trace
        result["payloads"] = Dictionary(uniqueKeysWithValues: request.methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
