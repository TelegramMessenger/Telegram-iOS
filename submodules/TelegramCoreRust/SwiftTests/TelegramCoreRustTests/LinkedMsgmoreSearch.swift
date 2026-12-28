#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func searchMorePeer(_ value: Any) -> PeerId {
    PeerId((value as! NSNumber).int64Value)
}

private func searchMoreId(_ peer: Any, _ id: Any) -> MessageId {
    let peerId = searchMorePeer(peer)
    let namespace = peerId.namespace == Namespaces.Peer.SecretChat ? Namespaces.Message.Local : Namespaces.Message.Cloud
    return MessageId(peerId: peerId, namespace: namespace, id: (id as! NSNumber).int32Value)
}

private func searchMoreResult(_ result: SearchMessagesResult) -> [Any] {
    let threads = result.threadInfo.map { [Int($0.key.id), $0.value.info.title] as [Any] }.sorted { ($0[0] as! Int) < ($1[0] as! Int) }
    return [result.messages.map { $0.id.id }, result.readStates.keys.map { $0.toInt64() }.sorted(), threads, result.totalCount,
        result.completed]
}

func observeLinkedMsgmoreSearch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers([31], in: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String {
                    return .error(error)
                }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        func search(_ location: SearchMessagesLocation, _ query: String) throws -> SearchMessagesResult {
            try host.first(_internal_searchMessages(account: account, location: location, query: query, state: nil, centerId: nil)).0
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "message":
                let id = searchMoreId(action[1], action[2])
                let thread = (action[5] as? NSNumber).map { MessageId(peerId: id.peerId, namespace: id.namespace, id: $0.int32Value) }
                let attributes: [MessageAttribute] = thread.map {
                    [ReplyMessageAttribute(messageId: $0, threadMessageId: $0, quote: nil, isQuote: false, innerSubject: nil)]
                } ?? []
                try host.first(account.postbox.transaction { transaction in
                    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: thread.map { Int64($0.id) }, timestamp: (action[3] as! NSNumber).int32Value, flags: [.Incoming], tags: [], globalTags: [],
                        localTags: [], forwardInfo: nil, authorId: PeerId(31), text: action[4] as! String, attributes: attributes,
                        media: [])], location: .Random)
                })
            case "thread":
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: PeerId(31),
                    info: .init(title: action[3] as! String, icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false,
                    maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false,
                    notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
                try host.first(account.postbox.transaction { transaction in
                    transaction.setMessageHistoryThreadInfo(peerId: searchMorePeer(action[1]), threadId: (action[2] as! NSNumber).int64Value,
                        info: StoredMessageHistoryThreadInfo(data: CodableEntry(data)!, summary: StoredMessageHistoryThreadInfo.Summary(
                            totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
                })
            case "read":
                let id = searchMoreId(action[1], action[2])
                try host.first(account.postbox.transaction { transaction in
                    transaction.resetIncomingReadStates([id.peerId: [id.namespace: .idBased(maxIncomingReadId: id.id, maxOutgoingReadId: 0,
                        maxKnownId: id.id, count: 0, markedUnread: false)]])
                })
            case "peerSearch":
                trace.append(searchMoreResult(try search(.peer(peerId: searchMorePeer(action[1]), fromId: nil, tags: nil, reactions: nil,
                    threadId: nil, minDate: nil, maxDate: nil), action[2] as! String)))
            case "generalSearch":
                trace.append(searchMoreResult(try search(.general(scope: .everywhere, groupId: nil, tags: nil,
                    minDate: (action[2] as? NSNumber)?.int32Value, maxDate: (action[3] as? NSNumber)?.int32Value, folderId: nil,
                    communityId: nil), action[1] as! String)))
            case "byTime":
                let found = try host.first(_internal_searchMessageIdByTimestamp(account: account, peerId: searchMorePeer(action[1]),
                    threadId: nil, timestamp: (action[2] as! NSNumber).int32Value))
                trace.append(found.map { $0.id as Any } ?? NSNull())
            case "equality":
                let peer = searchMorePeer(action[1])
                let load: (Int) throws -> Message = { number in
                    let id = searchMoreId(action[1], (action[2] as! [NSNumber])[number])
                    return try host.first(account.postbox.transaction { $0.getMessage(id)! })
                }
                let first = try load(0)
                let second = try load(1)
                try host.first(account.postbox.transaction { transaction in
                    transaction.updateMessage(first.id, update: { current in
                        .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId,
                            groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp,
                            flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags,
                            localTags: current.localTags, forwardInfo: nil, authorId: current.author?.id, text: "edited",
                            attributes: current.attributes, media: current.media))
                    })
                })
                let edited = try load(0)
                let result: ([Message]) -> SearchMessagesResult = { messages in
                    SearchMessagesResult(messages: messages, readStates: [:], threadInfo: [:], totalCount: Int32(peer.id._internalGetInt64Value()),
                        completed: true)
                }
                trace.append([result([first]) == result([first]), result([first]) == result([]), result([first]) == result([second]),
                    result([first]) == result([edited])])
            case "remoteUser":
                let outcome = try host.terminal(_internal_updatedRemotePeer(accountPeerId: account.peerId, postbox: account.postbox,
                    network: account.network, peer: .user(id: (action[1] as! NSNumber).int64Value, accessHash: 5)))
                trace.append(outcome)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
