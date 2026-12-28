#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func topicsPeer(_ fields: [String: Any]) throws -> Peer {
    let id = PeerId((fields["id"] as! NSNumber).int64Value)
    let kind = fields["kind"] as! String
    let hash = (fields["hash"] as? NSNumber).map { TelegramPeerAccessHash.personal($0.int64Value) }
    switch kind {
    case "forum", "monoforum", "channel":
        let flags: TelegramChannelFlags = kind == "forum" ? [.isForum] : (kind == "monoforum" ? [.isMonoforum] : [])
        return TelegramChannel(id: id, accessHash: hash, title: "Channel", username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    case "user", "bot":
        return TelegramUser(id: id, accessHash: hash, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: kind == "bot" ? BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [],
            emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func topicsData(_ data: MessageHistoryThreadData?) -> Any {
    guard let data else { return NSNull() }
    return [data.info.title, data.info.icon.map { String($0) as Any } ?? NSNull(), data.info.iconColor, data.author.toInt64(),
        data.creationDate, data.isOwnedByMe, data.incomingUnreadCount, data.isMarkedUnread, data.maxIncomingReadId,
        data.maxOutgoingReadId, data.maxKnownMessageId, data.isClosed, data.isHidden, data.isMessageFeeRemoved] as [Any]
}

private func topicsIndex(_ index: StoredPeerThreadCombinedState.Index?) -> Any {
    guard let index else { return NSNull() }
    return [Int64(index.timestamp), index.threadId, Int64(index.messageId)]
}

private func topicsPage(_ page: LoadMessageHistoryThreadsResult) -> [String: Any] {
    [
        "peer": page.peerId.toInt64(),
        "items": page.items.map { item -> [Any] in
            [item.threadId, item.topMessage, item.unreadReactionsCount, topicsData(item.data), topicsIndex(item.index),
                item.threadPeer.map { $0.id.toInt64() as Any } ?? NSNull()]
        },
        "messages": page.messages.map { message -> [Any] in
            guard case let .Id(id) = message.id else { return [] }
            return [id.peerId.toInt64(), id.id, message.threadId.map { $0 as Any } ?? NSNull(), message.timestamp]
        },
        "pins": page.pinnedThreadIds.map { $0 as Any } ?? NSNull(),
        "boundary": topicsIndex(page.combinedState.validIndexBoundary)
    ]
}

private func topicsCollect<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase, _ map: @escaping (T) -> Any) throws -> [Any] {
    let values = Atomic<[Any]>(value: [])
    let success = try host.terminal(signal |> beforeNext { value in
        _ = values.modify { $0 + [map(value)] }
    })
    return values.with { $0 } + [success ? "completed" : "failed"]
}

private func topicsFetched(_ value: FetchForumChannelTopicResult) -> Any {
    switch value {
    case .progress:
        return "progress"
    case let .result(info):
        guard let info else { return ["result"] as [Any] }
        return ["result", info.title, info.icon.map { String($0) as Any } ?? NSNull(), info.iconColor] as [Any]
    }
}

func observeLinkedStateForumTopics(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        let peers = try (input["peers"] as! [[String: Any]]).map(topicsPeer)
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, new in new })
        })
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let error = reply as? String { return .error(error) }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        var pages: [String: LoadMessageHistoryThreadsResult] = [:]
        var trace: [Any] = []
        for action in input["actions"] as! [[String: Any]] {
            let op = action["op"] as! String
            let peer = PeerId((action["peer"] as? NSNumber)?.int64Value ?? account.peerId.toInt64())
            let thread = (action["thread"] as? NSNumber)?.int64Value ?? 0
            switch op {
            case "create":
                let icon = (action["icon"] as? String).map { Int64($0)! }
                let title = action["title"] as! String
                let color = (action["color"] as! NSNumber).int32Value
                let missing = action["titleMissing"] as? Bool ?? false
                let signal = missing
                    ? _internal_createForumChannelTopic(postbox: account.postbox, network: account.network, stateManager: account.stateManager,
                        accountPeerId: account.peerId, peerId: peer, title: title, iconColor: color, iconFileId: icon, isTitleMissing: true)
                    : _internal_createForumChannelTopic(account: account, peerId: peer, title: title, iconColor: color, iconFileId: icon)
                trace.append(try topicsCollect(signal, host: host) { $0 })
            case "holes":
                trace.append(try host.first(account.postbox.transaction { transaction -> [[Int]] in
                    transaction.getThreadIndexHoles(peerId: peer, threadId: thread, namespace: Namespaces.Message.Cloud).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
                }))
            case "thread":
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    topicsData(transaction.getMessageHistoryThreadInfo(peerId: peer, threadId: thread)?.data.get(MessageHistoryThreadData.self))
                }))
            case "seedThread":
                let data = MessageHistoryThreadData(creationDate: 5, isOwnedByMe: false, author: peer,
                    info: .init(title: action["title"] as! String, icon: (action["icon"] as? String).map { Int64($0)! }, iconColor: 7),
                    incomingUnreadCount: 4, isMarkedUnread: false, maxIncomingReadId: (action["read"] as! NSNumber).int32Value,
                    maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings,
                    isMessageFeeRemoved: false)
                let top = StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(thread)), customStableId: nil,
                    globallyUniqueId: nil, groupingKey: nil, threadId: thread, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [],
                    localTags: [], forwardInfo: nil, authorId: nil, text: "top", attributes: [], media: [])
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages([top], location: .UpperHistoryBlock)
                    transaction.setMessageHistoryThreadInfo(peerId: peer, threadId: thread, info: StoredMessageHistoryThreadInfo(data)!)
                })
                trace.append(NSNull())
            case "fetch":
                trace.append(try topicsCollect(_internal_fetchForumChannelTopic(account: account, peerId: peer, threadId: thread), host: host, topicsFetched))
            case "edit":
                trace.append(try host.terminal(_internal_editForumChannelTopic(account: account, peerId: peer, threadId: thread, title: "T", iconFileId: nil)))
            case "close":
                trace.append(try host.terminal(_internal_setForumChannelTopicClosed(account: account, id: peer, threadId: thread, isClosed: true)))
            case "hide":
                trace.append(try host.terminal(_internal_setForumChannelTopicHidden(account: account, id: peer, threadId: thread, isHidden: true)))
            case "pin":
                trace.append(try host.terminal(_internal_setForumChannelPinnedTopics(account: account, id: peer, threadIds: [thread])))
            case "page":
                let offset = (action["offset"] as? [NSNumber]).map {
                    StoredPeerThreadCombinedState.Index(timestamp: $0[0].int32Value, threadId: $0[1].int64Value, messageId: $0[2].int32Value)
                }
                let signal = _internal_requestMessageHistoryThreads(accountPeerId: account.peerId, postbox: account.postbox,
                    network: account.network, peerId: peer, query: nil, offsetIndex: offset, limit: 10)
                let page = try host.first(signal
                    |> map(Optional.some)
                    |> `catch` { _ -> Signal<LoadMessageHistoryThreadsResult?, NoError> in .single(nil) })
                if let page {
                    pages[action["name"] as! String] = page
                    trace.append(topicsPage(page))
                } else {
                    trace.append("generic")
                }
            case "write":
                let page = pages[action["name"] as! String]!
                _ = try host.first(account.postbox.transaction { transaction in
                    applyLoadMessageHistoryThreadsResults(accountPeerId: account.peerId, transaction: transaction, results: [page], counterWrite: .page)
                })
                trace.append(NSNull())
            case "merge":
                let page = pages[action["name"] as! String]!
                let removed = (action["removed"] as! [NSNumber]).map { $0.int64Value }
                trace.append(try host.first(account.postbox.transaction { transaction -> [[Int64]] in
                    applyLoadMessageHistoryThreadsResultMerging(accountPeerId: account.peerId, transaction: transaction, result: page, removed: removed, fetchStartedAt: 7000)
                    var rows: [[Int64]] = []
                    transaction.withAllMessages(peerId: page.peerId, namespace: Namespaces.Message.Cloud) { message in
                        rows.append([Int64(message.id.id), message.threadId ?? 0])
                        return true
                    }
                    return rows.sorted { $0[0] < $1[0] }
                }))
            case "seedLoose":
                let loose = StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: Int32(thread)), customStableId: nil,
                    globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [],
                    localTags: [], forwardInfo: nil, authorId: nil, text: "loose", attributes: [], media: [])
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages([loose], location: .UpperHistoryBlock)
                })
                trace.append(NSNull())
            case "state":
                let threads = (action["threads"] as! [NSNumber]).map { $0.int64Value }
                trace.append(try host.first(account.postbox.transaction { transaction -> [String: Any] in
                    [
                        "pins": transaction.getPeerPinnedThreads(peerId: peer),
                        "boundary": topicsIndex(transaction.getPeerThreadCombinedState(peerId: peer)?.validIndexBoundary),
                        "threads": threads.map { thread -> Any in
                            topicsData(transaction.getMessageHistoryThreadInfo(peerId: peer, threadId: thread)?.data.get(MessageHistoryThreadData.self))
                        }
                    ]
                }))
            case "fill":
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                        state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                })
                trace.append(try host.terminal(_internal_fillSavedMessageHistory(accountPeerId: account.peerId, postbox: account.postbox, network: account.network)))
            case "observe":
                let emitted = Atomic<Int>(value: 0)
                var topics: ForumChannelTopics? = ForumChannelTopics(account: account, peerId: peer)
                let subscription = topics!.state.start(next: { _ in _ = emitted.modify { $0 + 1 } })
                _ = try host.first(account.postbox.transaction { _ in true })
                subscription.dispose()
                topics = nil
                let info = EngineMessageHistoryThread.Info(title: "Row", icon: nil, iconColor: 3)
                let index = MessageIndex(id: MessageId(peerId: peer, namespace: 0, id: 4), timestamp: 9)
                let row = ForumChannelTopics.Item(id: thread, info: info, index: index, topMessage: nil)
                var other = row
                other.id += 1
                let state = ForumChannelTopics.State(items: [row])
                let infos = [EngineMessageHistoryThread.Info(title: "Row", icon: nil, iconColor: 3), EngineMessageHistoryThread.Info(title: "Other", icon: nil, iconColor: 3),
                    EngineMessageHistoryThread.Info(title: "Row", icon: 1, iconColor: 3), EngineMessageHistoryThread.Info(title: "Row", icon: nil, iconColor: 4)].map { $0 == info }
                trace.append([infos, emitted.with { $0 }, state == ForumChannelTopics.State(items: [row]), state == ForumChannelTopics.State(items: [other]),
                    state.items.map { [$0.id, $0.info.title, $0.index.timestamp, $0.topMessage == nil] as [Any] }] as [Any])
                _ = topics
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["payloads"] = Dictionary(uniqueKeysWithValues: (input["methods"] as! [String]).map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
