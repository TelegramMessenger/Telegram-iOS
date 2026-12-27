#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias ThreadFields = [String: Any]

private func threadChannel(_ fields: ThreadFields) -> TelegramChannel {
    TelegramChannel(id: PeerId(fields["peer"] as! Int64), accessHash: .personal(fields["hash"] as! Int64),
        title: fields["title"] as! String, username: nil, photo: [], creationDate: fields["date"] as! Int32,
        version: fields["version"] as! Int32, participationStatus: .member,
        info: fields["broadcast"] as! Bool ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
        flags: TelegramChannelFlags(rawValue: fields["flags"] as! Int32), restrictionInfo: nil, adminRights: nil,
        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func threadIdFromFields(_ fields: ThreadFields) -> MessageId {
    MessageId(peerId: PeerId(fields["peer"] as! Int64), namespace: fields["namespace"] as! Int32, id: fields["id"] as! Int32)
}

private func threadMessage(_ fields: ThreadFields) -> StoreMessage {
    var attributes: [MessageAttribute] = []
    if let source = fields["source"] as? ThreadFields {
        attributes.append(SourceReferenceMessageAttribute(messageId: threadIdFromFields(source)))
    }
    if let replies = fields["replies"] as? ThreadFields {
        attributes.append(ReplyThreadMessageAttribute(count: replies["count"] as! Int32,
            latestUsers: (replies["users"] as! [Int64]).map { PeerId($0) },
            commentsPeerId: (replies["peer"] as? Int64).map { PeerId($0) },
            maxMessageId: replies["max"] as? Int32, maxReadMessageId: replies["read"] as? Int32))
    }
    return StoreMessage(id: threadIdFromFields(fields), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: fields["thread"] as? Int64, timestamp: fields["date"] as! Int32, flags: [.Incoming],
        tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: fields["text"] as! String,
        attributes: attributes, media: [])
}

private func threadTopic(_ fields: ThreadFields) -> MessageHistoryThreadData {
    MessageHistoryThreadData(creationDate: fields["date"] as! Int32, isOwnedByMe: fields["owned"] as! Bool,
        author: PeerId(fields["author"] as! Int64), info: .init(title: fields["title"] as! String,
        icon: fields["icon"] as? Int64, iconColor: fields["color"] as! Int32), incomingUnreadCount: fields["unread"] as! Int32,
        isMarkedUnread: fields["marked"] as! Bool, maxIncomingReadId: fields["inbox"] as! Int32,
        maxKnownMessageId: fields["max"] as! Int32, maxOutgoingReadId: fields["outbox"] as! Int32,
        isClosed: fields["closed"] as! Bool, isHidden: fields["hidden"] as! Bool,
        notificationSettings: .defaultSettings, isMessageFeeRemoved: fields["feeRemoved"] as! Bool)
}

private func threadMessageRow(_ id: MessageId) -> [Any] { [id.peerId.toInt64(), id.namespace, id.id] }
private func threadIndexRow(_ index: MessageIndex) -> [Any] { [threadMessageRow(index.id), index.timestamp] }
private func threadRanges(_ indices: IndexSet) -> [[Int]] { indices.rangeView.map { [$0.lowerBound, $0.upperBound] } }

private func threadRow(_ data: ChatReplyThreadMessage) -> [Any] {
    let anchor: Any
    switch data.initialAnchor {
    case .automatic: anchor = "automatic"
    case let .lowerBoundMessage(index): anchor = threadIndexRow(index)
    }
    return [data.peerId.toInt64(), data.threadId, data.channelMessageId.map(threadMessageRow) as Any,
        data.isChannelPost, data.isForumPost, data.isMonoforumPost, data.maxMessage.map(threadMessageRow) as Any,
        data.maxReadIncomingMessageId.map(threadMessageRow) as Any, data.maxReadOutgoingMessageId.map(threadMessageRow) as Any,
        data.unreadCount, threadRanges(data.initialFilledHoles), anchor, data.isNotAvailable, data.effectiveMessageId.map(threadMessageRow) as Any]
}

func observeLinkedReplyThreads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: ThreadFields = [:]
    try host.withAccount { account, engine in
        let channels = (input["channels"] as! [ThreadFields]).map(threadChannel)
        _ = try host.first(account.postbox.transaction { tx in
            tx.setState(AuthorizedAccountState(isTestingEnvironment: input["testing"] as! Bool,
                masterDatacenterId: input["dc"] as! Int32, peerId: account.peerId, state: nil, invalidatedChannels: []))
            updatePeersCustom(transaction: tx, peers: channels, update: { _, updated in updated })
        })
        try host.seedUsers(input["users"] as! [Int64], in: account)
        let scripts = input["replies"] as! [String: [Any]]
        for (method, values) in scripts {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let messages = TelegramEngine(account: account).messages
        var thread: ChatReplyThreadMessage?
        var context: ReplyThreadHistoryContext?
        let worker = MetaDisposable()
        defer { worker.dispose() }
        var trace: [Any] = []
        for action in input["actions"] as! [ThreadFields] {
            func peer() -> PeerId { PeerId(action["peer"] as! Int64) }
            func threadId() -> Int64 { action["thread"] as! Int64 }
            func id() -> MessageId { threadIdFromFields(action) }
            switch action["op"] as! String {
            case "store":
                let rows = (action["rows"] as! [ThreadFields]).map(threadMessage)
                _ = try host.first(account.postbox.transaction { $0.addMessages(rows, location: .UpperHistoryBlock) })
            case "topic":
                let entry = StoredMessageHistoryThreadInfo(threadTopic(action))!
                _ = try host.first(account.postbox.transaction { $0.setMessageHistoryThreadInfo(peerId: peer(), threadId: threadId(), info: entry) })
            case "close":
                let range = IndexSet(integersIn: (action["lo"] as! Int) ... (action["hi"] as! Int))
                _ = try host.first(account.postbox.transaction { tx in
                    replyThreadCloseFilledHoles(transaction: tx, peerId: peer(), threadId: threadId(), indices: range)
                })
            case "open":
                let value = Atomic<ChatReplyThreadMessage?>(value: nil)
                let completed = try host.terminal(messages.fetchChannelReplyThreadMessage(messageId: id(), atMessageId: action["at"] as? Int32)
                    |> map { item -> Void in _ = value.swap(item) })
                thread = value.with { $0 }
                trace.append([completed, thread.map(threadRow) as Any] as [Any])
            case "normalized":
                trace.append(threadRow(thread!.normalized))
            case "download":
                trace.append(try host.first(messages.downloadMessage(messageId: id()))?.text as Any)
            case "row":
                let row = try host.first(account.postbox.transaction { $0.getMessage(id()) })
                trace.append(row.map { [$0.threadId as Any, $0.text] as [Any] } as Any)
            case "holes":
                let holes = try host.first(account.postbox.transaction { tx in
                    tx.getThreadIndexHoles(peerId: peer(), threadId: threadId(), namespace: action["namespace"] as! Int32)
                })
                trace.append((action["indices"] as! [Int]).map { holes.contains($0) })
            case "counters":
                let attribute = try host.first(account.postbox.transaction { tx in
                    tx.getMessage(id())?.attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first
                })
                trace.append(attribute.map { reply -> [Any] in
                    [reply.count, reply.latestUsers.map { $0.toInt64() }, reply.commentsPeerId?.toInt64() as Any,
                     reply.maxMessageId as Any, reply.maxReadMessageId as Any]
                } as Any)
            case "context":
                context = ReplyThreadHistoryContext(account: account, peerId: thread!.peerId, data: thread!)
            case "state":
                let state = try host.first(context!.state)
                switch state.content {
                case let .thread(peerId, threadId, holes):
                    let ranges = holes.keys.sorted().map { [$0, threadRanges(holes[$0]!)] as [Any] }
                    trace.append([peerId.toInt64(), threadId, ranges, state.maxReadIncomingMessageId.map(threadMessageRow) as Any,
                        state.maxReadOutgoingMessageId.map(threadMessageRow) as Any] as [Any])
                case .messages: trace.append("messages")
                }
            case "requests":
                trace.append(engine.payloads(action["method"] as! String).map { Array($0) })
            case "unread":
                let after = action["after"] as? Int
                trace.append(try host.first(context!.unreadCount |> filter { $0 != after }))
            case "outgoing":
                let after = action["after"] as? Int32
                let outgoing = try host.first(context!.maxReadOutgoingMessageId |> filter { value in
                    guard let after else { return true }
                    return value?.id != after
                })
                trace.append(outgoing.map(threadMessageRow) as Any)
            case "read":
                context!.applyMaxReadIndex(messageIndex: MessageIndex(id: id(), timestamp: action["date"] as! Int32))
            case "queue":
                _ = try host.first(account.postbox.transaction { tx in
                    addPendingThreadRead(transaction: tx, peerId: peer(), threadId: threadId(), maxId: action["max"] as! Int32)
                })
            case "pending":
                let key = PreferencesKeys.pendingThreadReads
                let wait = action["wait"] as! Bool
                let queued = try host.first(account.postbox.preferencesView(keys: [key])
                    |> map { $0.values[key]?.get(PendingThreadReads.self)?.items ?? [] }
                    |> filter { !wait || !$0.isEmpty })
                trace.append(queued.map { [$0.peerId, $0.threadId, Int64($0.maxId)] })
            case "worker":
                worker.set(managedThreadReadPushes(postbox: account.postbox, network: account.network).start())
            case "pushed":
                trace.append(try host.terminal(pendingThreadReadPushed(postbox: account.postbox, peerId: peer(), threadId: threadId())))
            case "threads":
                let page = try host.first(messages.peerThreads(peerId: peer(), isMonoforum: action["mono"] as! Bool))
                trace.append([page.1, page.0.map { [$0.id, $0.data?.info.title as Any] as [Any] }] as [Any])
            case "boundary":
                let boundary = StoredPeerThreadCombinedState.Index(timestamp: action["date"] as! Int32,
                    threadId: threadId(), messageId: action["id"] as! Int32)
                let combined = StoredPeerThreadCombinedState(PeerThreadCombinedState(validIndexBoundary: boundary))!
                _ = try host.first(account.postbox.transaction { $0.setPeerThreadCombinedState(peerId: peer(), state: combined) })
            case "top":
                let top = try host.first(account.postbox.transaction { tx in
                    tx.getMessageHistoryThreadTopMessage(peerId: peer(), threadId: threadId(), namespaces: [action["namespace"] as! Int32])
                })
                trace.append(top.map(threadIndexRow) as Any)
            case "metadata":
                let data = try host.first(account.postbox.transaction { tx in
                    storedMessageHistoryThreadData(transaction: tx, peerId: peer(), threadId: threadId())
                })
                trace.append(data.map { [$0.incomingUnreadCount, $0.maxIncomingReadId, $0.maxKnownMessageId] } as Any)
            case "export":
                trace.append(try host.first(messages.exportMessageLink(peerId: PeerId(action["target"] as! Int64),
                    messageId: id(), isThread: action["isThread"] as! Bool)) as Any)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
