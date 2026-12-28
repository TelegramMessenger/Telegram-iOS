#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z2HexData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

private func z2DataHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func z2ParseApi<T>(_ value: Any?) throws -> T {
    let parsed = Api.parse(TelegramApi.Buffer(data: z2HexData(value as! String)))
    guard let typed = parsed as? T else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return typed
}

private func z2Reply(_ value: Any) -> ScriptedEngine.Reply {
    if let hex = value as? String {
        return .value(z2HexData(hex))
    }
    let dict = value as! [String: Any]
    return .rpcError(Int32(dict["code"] as? Int ?? 400), dict["error"] as! String)
}

private func z2PeerId(_ value: Any?) -> PeerId {
    let parts = (value as! String).split(separator: ":")
    let id = PeerId.Id._internalFromInt64Value(Int64(parts[1])!)
    switch parts[0] {
    case "u": return PeerId(namespace: Namespaces.Peer.CloudUser, id: id)
    case "g": return PeerId(namespace: Namespaces.Peer.CloudGroup, id: id)
    case "c": return PeerId(namespace: Namespaces.Peer.CloudChannel, id: id)
    default: return PeerId(namespace: Namespaces.Peer.SecretChat, id: id)
    }
}

private func z2MessageId(_ value: Any?) -> MessageId {
    let parts = (value as! String).split(separator: "/")
    return MessageId(peerId: z2PeerId(String(parts[0])), namespace: Int32(parts[1])!, id: Int32(parts[2])!)
}

private func z2AddedMessageSummaries(_ state: AccountMutableState) -> [String] {
    var out: [String] = []
    for op in state.operations {
        if case let .AddMessages(messages, location) = op {
            let loc: String
            switch location {
            case .Random: loc = "random"
            case .UpperHistoryBlock: loc = "upper"
            case .InOrder: loc = "inorder"
            default: loc = "other"
            }
            for message in messages {
                if case let .Id(id) = message.id {
                    out.append("\(loc):\(id.peerId.id._internalGetInt64Value())/\(id.id):\(message.text)")
                }
            }
        }
    }
    return out.sorted()
}

func observeLinkedZ2Resolve(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["case"] as! String
    var output: [String: Any] = [:]
    try host.withAccount { account, engine in
        let previousLog = Logger.shared.logToConsole
        Logger.shared.logToConsole = true
        defer { Logger.shared.logToConsole = previousLog }
        let accountPeerId = account.peerId
        switch kind {
        case "monoforum_missing_thread_peer":
            let channel: Api.Chat = try z2ParseApi(input["channel"])
            let userA: Api.User = try z2ParseApi(input["userA"])
            let userB: Api.User = try z2ParseApi(input["userB"])
            for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
                engine.enqueue(method, replies.map(z2Reply))
            }
            let chanPeerId = channel.peerId
            let userAPeerId = userA.peerId
            let userBPeerId = userB.peerId
            let missingPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(502))
            let state = try host.first(account.postbox.transaction { transaction -> AccountMutableState in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: [channel], users: [userA, userB]))
                var mutable = initialStateWithPeerIds(transaction, peerIds: Set([chanPeerId, userAPeerId]), activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: Set(), locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
                let m1 = StoreMessage(id: MessageId(peerId: chanPeerId, namespace: Namespaces.Message.Cloud, id: 11), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: userAPeerId.toInt64(), timestamp: 1500, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: userAPeerId, text: "a", attributes: [], media: [])
                let m2 = StoreMessage(id: MessageId(peerId: chanPeerId, namespace: Namespaces.Message.Cloud, id: 12), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: missingPeerId.toInt64(), timestamp: 1501, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: userAPeerId, text: "b", attributes: [], media: [])
                let m3 = StoreMessage(id: MessageId(peerId: chanPeerId, namespace: Namespaces.Message.Cloud, id: 13), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: userBPeerId.toInt64(), timestamp: 1502, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: userBPeerId, text: "c", attributes: [], media: [])
                mutable.addMessages([m1, m2, m3], location: .InOrder)
                return mutable
            })
            let resolved = try host.first(resolveForumThreads(accountPeerId: accountPeerId, postbox: account.postbox, source: .network(account.network), state: state))
            let payloads = engine.payloads("messages.getSavedDialogsByID")
            output["requestCount"] = payloads.count
            output["payloadLen"] = payloads.first?.count ?? 0
            output["opCount"] = resolved.operations.count

        case "story_from_existing_items":
            let peerId = z2PeerId(input["peer"])
            let storyIdVal = Int32((input["storyId"] as! NSNumber).intValue)
            let apiStory: Api.StoryItem = try z2ParseApi(input["story"])
            let storyId = StoryId(peerId: peerId, id: storyIdVal)
            try host.first(account.postbox.transaction { transaction -> Void in
                let storedItem = Stories.StoredItem(apiStoryItem: apiStory, peerId: peerId, transaction: transaction)!
                let entry = CodableEntry(storedItem)!
                transaction.setStoryItems(peerId: peerId, items: [StoryItemsTableEntry(value: entry, id: storyIdVal, expirationTimestamp: Int32.max, isCloseFriends: false, isLiveStream: false)])
                transaction.setStory(id: storyId, value: CodableEntry(data: Data()))
            })
            let beforeHasItem = try host.first(account.postbox.transaction { transaction -> Bool in
                if case .item = transaction.getStory(id: storyId)?.get(Stories.StoredItem.self) { return true }
                return false
            })
            let tag = try host.first(resolveStories(postbox: account.postbox, source: .network(account.network), accountPeerId: accountPeerId, storyIds: Set([storyId]), additionalPeers: AccumulatedPeers(), result: "ok"))
            let afterId = try host.first(account.postbox.transaction { transaction -> Int32 in
                if case let .item(item) = transaction.getStory(id: storyId)?.get(Stories.StoredItem.self) {
                    return item.id
                }
                return -1
            })
            output["beforeHasItem"] = beforeHasItem
            output["afterId"] = afterId
            output["tag"] = tag
            output["rpcCount"] = engine.payloads("stories.getStoriesByID").count

        case "rich_text_full_instant_page_emoji":
            let fileId = (input["fileId"] as! NSNumber).int64Value
            for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
                engine.enqueue(method, replies.map(z2Reply))
            }
            let emptyPage = InstantPage(blocks: [], media: [:], isComplete: false, rtl: false, url: "", views: nil)
            let fullPage = InstantPage(blocks: [.paragraph(.textCustomEmoji(fileId: fileId, alt: "e"))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let message = StoreMessage(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(200)), namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1500, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "hi", attributes: [RichTextMessageAttribute(instantPage: emptyPage, fullInstantPage: fullPage)], media: [])
            let tag = try host.first(resolveUnknownEmojiFiles(postbox: account.postbox, source: .network(account.network), messages: [message], reactions: [], result: "done"))
            let payloads = engine.payloads("messages.getCustomEmojiDocuments")
            output["tag"] = tag
            output["rpcCount"] = payloads.count
            output["payloadHex"] = payloads.first.map(z2DataHex) ?? ""

        case "associated_messages":
            let users: [Api.User] = try (input["users"] as? [String] ?? []).map(z2ParseApi)
            let chats: [Api.Chat] = try (input["chats"] as? [String] ?? []).map(z2ParseApi)
            let peerIds = Set((input["peers"] as? [String] ?? []).map(z2PeerId))
            let generalIds = Set((input["generalIds"] as? [String] ?? []).map(z2MessageId))
            var replyIds = ReferencedReplyMessageIds()
            for pair in input["replyIds"] as? [[String]] ?? [] {
                replyIds.add(sourceId: z2MessageId(pair[0]), targetId: z2MessageId(pair[1]))
            }
            let repeatsThreads = input["repeatsThreads"] as? Bool ?? true
            let staleRetry = input["staleRetry"] as? Bool ?? false
            if staleRetry {
                let attempts = Atomic<Int>(value: 0)
                let replies = (input["staleReplies"] as! [Any]).map(z2Reply)
                FetchedAnswerAge.maximum = -1.0
                engine.route("messages.getMessages") { _ in
                    let attempt = attempts.modify { $0 + 1 }
                    if attempt >= 2 {
                        FetchedAnswerAge.maximum = FetchedAnswerAge.defaultMaximum
                    }
                    return replies[min(attempt - 1, replies.count - 1)]
                }
            } else {
                for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
                    engine.enqueue(method, replies.map(z2Reply))
                }
            }
            defer { FetchedAnswerAge.maximum = FetchedAnswerAge.defaultMaximum }
            let state = try host.first(account.postbox.transaction { transaction -> AccountMutableState in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
                return initialStateWithPeerIds(transaction, peerIds: peerIds, activeChannelIds: Set(), referencedReplyMessageIds: replyIds, referencedGeneralMessageIds: generalIds, peerIdsRequiringLocalChatState: Set(), locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
            })
            let resolved = try host.first(resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: state, repeatsThreads: repeatsThreads))
            output["added"] = z2AddedMessageSummaries(resolved)
            output["msgRpcCount"] = engine.payloads("messages.getMessages").count
            output["chanRpcCount"] = engine.payloads("channels.getMessages").count

        case "missing_peer_chat_infos_error":
            let users: [Api.User] = try (input["users"] as? [String] ?? []).map(z2ParseApi)
            let peerIds = Set((input["peers"] as? [String] ?? []).map(z2PeerId))
            for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
                engine.enqueue(method, replies.map(z2Reply))
            }
            let state = try host.first(account.postbox.transaction { transaction -> AccountMutableState in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 10, qts: 0, date: 1000, seq: 0), invalidatedChannels: []))
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: [], users: users))
                return initialStateWithPeerIds(transaction, peerIds: peerIds, activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: peerIds, locallyGeneratedMessageTimestamps: [:], storedStories: [:])!
            })
            let (resolved, hadError) = try host.first(resolveMissingPeerChatInfos(accountPeerId: accountPeerId, network: account.network, state: state))
            output["hadError"] = hadError
            output["chatInfoCount"] = resolved.peerChatInfos.count
            output["rpcCount"] = engine.payloads("messages.getPeerDialogs").count

        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return output
}
#endif
