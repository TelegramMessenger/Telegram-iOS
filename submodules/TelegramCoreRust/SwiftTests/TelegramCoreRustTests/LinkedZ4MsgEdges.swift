#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class Z4MsgEdgesForeignItem: AdditionalChatListItem {
    let peerId: PeerId
    let includeIfNoHistory = false

    init(peerId: PeerId) {
        self.peerId = peerId
    }

    init(decoder: PostboxDecoder) {
        self.peerId = PeerId(decoder.decodeInt64ForKey("peerId", orElse: 0))
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.peerId.toInt64(), forKey: "peerId")
    }

    func isEqual(to other: AdditionalChatListItem) -> Bool {
        return (other as? Z4MsgEdgesForeignItem)?.peerId == self.peerId
    }
}

private let z4MsgEdgesForeignRegistration: Void = declareEncodable(Z4MsgEdgesForeignItem.self, f: { Z4MsgEdgesForeignItem(decoder: $0) })

private func z4MsgEdgesMessage(_ id: MessageId, threadId: Int64?, timestamp: Int32) -> StoreMessage {
    StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: timestamp, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "stored", attributes: [], media: [])
}

func observeLinkedZ4MsgEdges(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, network in
        try host.seedUsers([41, 42], in: account)
        for (method, values) in input["replies"] as! [String: [Any]] {
            network.enqueue(method, values.map { value in
                return .value(Data(value as! [UInt8]))
            })
        }
        for action in input["actions"] as! [[String: Any]] {
            let peerId = PeerId(action["peer"] as! Int64)
            switch action["op"] as! String {
            case "additionalItems":
                _ = z4MsgEdgesForeignRegistration
                let promo = action["promo"] as! Bool
                let item: AdditionalChatListItem = promo ? PromoChatListItem(peerId: peerId, kind: .proxy) : Z4MsgEdgesForeignItem(peerId: peerId)
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages([z4MsgEdgesMessage(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), threadId: nil, timestamp: 100)], location: .UpperHistoryBlock)
                    transaction.replaceAdditionalChatListItems([item])
                })
                let view = try host.first(account.postbox.tailChatListView(groupId: .root, count: 10, summaryComponents: ChatListEntrySummaryComponents())
                |> map { view, _ in view })
                let list = EngineChatList(view, accountPeerId: account.peerId)
                trace.append([view.additionalItemEntries.count, list.additionalItems.map { item -> [Any] in
                    return [item.item.renderedPeer.peerId.toInt64(), item.promoInfo.content == .proxy]
                }] as [Any])
            case "openDeletedThread":
                let threadId = action["thread"] as! Int64
                let deletedId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(action["deleted"] as! Int64))
                let channel = TelegramChannel(id: peerId, accessHash: .personal(action["hash"] as! Int64), title: "Thread", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 1, peerId: account.peerId, state: nil, invalidatedChannels: []))
                    updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
                    _ = transaction.addMessages([z4MsgEdgesMessage(deletedId, threadId: threadId, timestamp: 130)], location: .UpperHistoryBlock)
                })
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.deleteMessages([deletedId], forEachMedia: nil)
                })
                let opened = Atomic<ChatReplyThreadMessage?>(value: nil)
                let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(threadId))
                let completed = try host.terminal(TelegramEngine(account: account).messages.fetchChannelReplyThreadMessage(messageId: messageId, atMessageId: nil)
                |> map { value -> Void in _ = opened.swap(value) })
                let thread = opened.with { $0 }!
                let anchor: Any
                switch thread.initialAnchor {
                case .automatic:
                    anchor = "automatic"
                case let .lowerBoundMessage(index):
                    anchor = index.id.id
                }
                let stored = try host.first(account.postbox.transaction { $0.getMessage(deletedId) != nil })
                trace.append([completed, thread.maxMessage?.id as Any, thread.initialFilledHoles.rangeView.map { [$0.lowerBound, $0.upperBound] }, anchor, stored] as [Any])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in (input["replies"] as! [String: [Any]]).keys {
            payloads[method] = network.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": payloads]
}
#endif
