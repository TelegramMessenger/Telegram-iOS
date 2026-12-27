#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func interactivePeer(_ fields: [Int64]) -> PeerId {
    PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func interactiveId(_ fields: [Int64]) -> MessageId {
    MessageId(peerId: interactivePeer(fields), namespace: Int32(fields[2]), id: Int32(fields[3]))
}

private func interactiveIndex(_ fields: [Int64]) -> MessageIndex {
    MessageIndex(id: interactiveId(fields), timestamp: Int32(fields[4]))
}

private func interactiveRow(_ row: [Any]) throws -> StoreMessage {
    let id = interactiveId(row[0] as! [Int64])
    var attributes: [MessageAttribute] = []
    var media: [Media] = []
    for a in row[5] as! [[Any]] {
        switch a[0] as! String {
        case "mention": attributes.append(ConsumablePersonalMentionMessageAttribute(consumed: a[1] as! Bool, pending: a[2] as! Bool))
        case "content": attributes.append(ConsumableContentMessageAttribute(consumed: a[1] as! Bool))
        case "remove": attributes.append(AutoremoveTimeoutMessageAttribute(timeout: a[1] as! Int32, countdownBeginTime: a[2] as? Int32))
        case "clear": attributes.append(AutoclearTimeoutMessageAttribute(timeout: a[1] as! Int32, countdownBeginTime: a[2] as? Int32))
        case "reaction":
            let reaction = MessageReaction(value: .builtin(a[1] as! String), count: a[2] as! Int32, chosenOrder: nil)
            let recent = ReactionsMessageAttribute.RecentPeer(value: reaction.value, isLarge: a[3] as! Bool, isUnseen: a[4] as! Bool,
                isMy: a[5] as! Bool, peerId: PeerId(a[6] as! Int64), timestamp: a[7] as? Int32)
            attributes.append(ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [reaction], recentPeers: [recent], topPeers: []))
        case "poll":
            let results = TelegramMediaPollResults(voters: [], totalVoters: a[2] as? Int32, recentVoters: [], solution: nil, hasUnseenVotes: a[3] as? Bool, canViewStats: false)
            media.append(TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: a[1] as! Int64), publicity: .public,
                kind: .poll(multipleAnswers: false), text: a[4] as! String, textEntities: [], options: [], correctAnswers: nil,
                results: results, isClosed: a[5] as! Bool, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0))
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: row[1] as? Int64,
        timestamp: row[2] as! Int32, flags: .init(rawValue: row[3] as! UInt32), tags: [], globalTags: [], localTags: [],
        forwardInfo: nil, authorId: id.peerId, text: row[4] as! String, attributes: attributes, media: media)
}

private func interactiveRecent(_ peer: ReactionsMessageAttribute.RecentPeer) -> [Any] {
    [peer.peerId.toInt64(), peer.isLarge, peer.isUnseen, peer.isMy, peer.timestamp as Any]
}

private func interactiveStored(_ tx: Transaction, _ id: MessageId) -> Any {
    guard let message = tx.getMessage(id) else { return NSNull() }
    var attributes: [Any] = []
    for attr in message.attributes {
        switch attr {
        case let a as ConsumablePersonalMentionMessageAttribute: attributes.append(["mention", a.consumed, a.pending] as [Any])
        case let a as ConsumableContentMessageAttribute: attributes.append(["content", a.consumed] as [Any])
        case let a as AutoremoveTimeoutMessageAttribute: attributes.append(["remove", a.timeout, a.countdownBeginTime as Any, a.automaticTimestampBasedAttribute?.1 as Any] as [Any])
        case let a as AutoclearTimeoutMessageAttribute: attributes.append(["clear", a.timeout, a.countdownBeginTime as Any, a.automaticTimestampBasedAttribute?.1 as Any] as [Any])
        case let a as ReactionsMessageAttribute:
            attributes.append(["reaction", a.hasUnseen, a.reactions.map { $0.count }, a.recentPeers.map(interactiveRecent)] as [Any])
        default: attributes.append(String(describing: type(of: attr)))
        }
    }
    let polls = message.media.compactMap { $0 as? TelegramMediaPoll }.map { [$0.pollId.id, $0.results.totalVoters as Any, $0.results.hasUnseenVotes as Any] as [Any] }
    return [attributes, polls, tx.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id) is ConsumePersonalMessageAction,
            tx.getPendingMessageAction(type: .readReactionOrPollVote, id: id) is ReadReactionAction] as [Any]
}

private func interactiveForum(_ a: [Any]) -> TelegramChannel {
    TelegramChannel(id: interactivePeer(a[1] as! [Int64]), accessHash: .personal(a[2] as! Int64), title: a[3] as! String,
        username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])),
        flags: .init(rawValue: a[4] as! Int32), restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
        usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func interactiveLink(_ id: String, _ title: ServerSuggestionInfo.Item.Text, _ text: ServerSuggestionInfo.Item.Text, _ url: String) -> [Any] {
    [id, title.string, text.string, url, title.entities.map { [$0.range.lowerBound, $0.range.upperBound] }]
}

func observeLinkedInteractiveReads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        let engine = TelegramEngine(account: account)
        let messages = engine.messages
        let notices = engine.notices
        let hook = MetaDisposable()
        defer { hook.dispose() }
        let range = Atomic<VisibleMessageRange?>(value: nil)
        let callbacks = Atomic<[MessageId: [ReactionsMessageAttribute.RecentPeer]]>(value: [:])
        for (method, replies) in input["replies"] as! [String: [Any]] {
            network.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        for a in input["actions"] as! [[Any]] {
            func peer() -> PeerId { interactivePeer(a[1] as! [Int64]) }
            func id() -> MessageId { interactiveId(a[1] as! [Int64]) }
            switch a[0] as! String {
            case "users": try host.seedUsers(a[1] as! [Int64], in: account)
            case "forum":
                let forum = interactiveForum(a)
                _ = try host.terminal(account.postbox.transaction { tx in updatePeersCustom(transaction: tx, peers: [forum], update: { _, new in new }) })
            case "hook": hook.set(messages.installInteractiveReadMessagesAction(peerId: peer(), threadId: a[2] as? Int64))
            case "visible":
                hook.set(messages.installInteractiveReadReactionsAction(peerId: peer(), getVisibleRange: { range.with { $0 } }, didReadReactionsInMessages: { items in
                    _ = callbacks.modify { $0.merging(items, uniquingKeysWith: { _, new in new }) }
                }))
            case "range": _ = range.swap(VisibleMessageRange(lowerBound: interactiveIndex(a[1] as! [Int64]), upperBound: (a[2] as? [Int64]).map(interactiveIndex)))
            case "callbacks":
                let read = callbacks.swap([:])
                trace.append((a[1] as! [[Int64]]).map { read[interactiveId($0)]?.map(interactiveRecent) as Any })
            case "dispose": hook.set(nil)
            case "flush": _ = try host.first(account.postbox.transaction { _ in () })
            case "insert":
                let rows = try (a[1] as! [[Any]]).map(interactiveRow)
                _ = try host.terminal(account.postbox.transaction { $0.addMessages(rows, location: .UpperHistoryBlock) })
            case "update":
                let updated = try interactiveRow(a[2] as! [Any])
                _ = try host.terminal(account.postbox.transaction { $0.updateMessage(id(), update: { _ in .update(updated) }) })
            case "rows":
                let ids = (a[1] as! [[Int64]]).map(interactiveId)
                trace.append(try host.first(account.postbox.transaction { tx in ids.map { interactiveStored(tx, $0) } }))
            case "version": trace.append(try host.first(account.postbox.transaction { $0.getMessage(id())?.stableVersion }) as Any)
            case "now": trace.append(Int32(Date().timeIntervalSince1970))
            case "consume": trace.append(try host.terminal(messages.markMessageContentAsConsumedInteractively(messageId: id())))
            case "receipt":
                let ids = (a[1] as! [[Int64]]).map(interactiveId)
                _ = try host.terminal(account.postbox.transaction { tx in
                    for key in ids { applySecretOutgoingMessageReadActions(transaction: tx, id: key, beginCountdownAt: a[2] as! Int32) }
                })
            case "reset":
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.resetIncomingReadStates([peer(): [a[2] as! Int32: .idBased(maxIncomingReadId: a[3] as! Int32, maxOutgoingReadId: a[4] as! Int32,
                        maxKnownId: a[5] as! Int32, count: a[6] as! Int32, markedUnread: a[7] as! Bool)]])
                })
            case "state":
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    let state = tx.getCombinedPeerReadState(peer())?.states.first(where: { $0.0 == (a[2] as! Int32) })?.1
                    guard case let .idBased(incoming, outgoing, _, count, marked)? = state else { return NSNull() }
                    return [incoming, outgoing, count, marked] as [Any]
                }))
            case "maxId": trace.append(try host.first(messages.applyMaxReadMessageIdInteractively(messageId: id())))
            case "maxIndex": trace.append(try host.terminal(messages.applyMaxReadIndexInteractively(index: interactiveIndex(a[1] as! [Int64]))))
            case "seedTopic":
                let data = MessageHistoryThreadData(creationDate: a[3] as! Int32, isOwnedByMe: false, author: PeerId(a[4] as! Int64),
                    info: .init(title: a[5] as! String, icon: nil, iconColor: 0), incomingUnreadCount: a[6] as! Int32,
                    isMarkedUnread: a[7] as! Bool, maxIncomingReadId: a[8] as! Int32, maxKnownMessageId: a[9] as! Int32,
                    maxOutgoingReadId: a[10] as! Int32, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                _ = try host.terminal(account.postbox.transaction { $0.setMessageHistoryThreadInfo(peerId: peer(), threadId: a[2] as! Int64, info: StoredMessageHistoryThreadInfo(data)) })
            case "fill":
                _ = try host.terminal(account.postbox.transaction { tx in
                    replyThreadCloseFilledHoles(transaction: tx, peerId: peer(), threadId: a[2] as! Int64, indices: IndexSet(integersIn: (a[3] as! Int)...(a[4] as! Int)))
                })
            case "topic":
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    guard let t = storedMessageHistoryThreadData(transaction: tx, peerId: peer(), threadId: a[2] as! Int64) else { return NSNull() }
                    return [t.maxIncomingReadId, t.incomingUnreadCount, t.maxKnownMessageId, t.maxOutgoingReadId, t.isMarkedUnread] as [Any]
                }))
            case "toggle": trace.append(try host.terminal(messages.togglePeerUnreadMarkInteractively(peerId: peer(), threadId: a[2] as! Int64, setToValue: a[3] as? Bool)))
            case "mark": trace.append(try host.terminal(messages.markForumThreadAsRead(peerId: peer(), threadId: a[2] as! Int64)))
            case "markMany": trace.append(try host.terminal(messages.markForumThreadsAsRead(peerId: peer(), threadIds: a[2] as! [Int64])))
            case "pending":
                let pending = try host.first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items })
                trace.append(pending?.map { [$0.peerId, $0.threadId, Int64($0.maxId)] } as Any)
            case "legacy": trace.append((a[1] as! [String]).map { ServerProvidedSuggestion(string: $0)?.id as Any })
            case "seedNotices":
                let links = (a[2] as! [[Any]]).map { fields in
                    let bold = (fields[4] as! [[Int]]).map { MessageTextEntity(range: $0[0]..<$0[1], type: .Bold) }
                    return ServerSuggestionInfo.Item(id: fields[0] as! String, title: .init(string: fields[1] as! String, entities: bold),
                        text: .init(string: fields[2] as! String, entities: []), action: .link(url: fields[3] as! String))
                }
                let info = ServerSuggestionInfo(legacyItems: a[1] as! [String], items: links, dismissedIds: a[3] as! [String])
                _ = try host.terminal(account.postbox.transaction { $0.updatePreferencesEntry(key: PreferencesKeys.serverSuggestionInfo(), { _ in PreferencesEntry(info) }) })
            case "shown":
                trace.append(try host.first(notices.getServerProvidedSuggestions()).map { suggestion -> Any in
                    if case let .link(id, url, title, subtitle) = suggestion { return interactiveLink(id, title, subtitle, url) }
                    return suggestion.id
                })
            case "dismissed": trace.append(try host.first(notices.getServerDismissedSuggestions()))
            case "dismiss": trace.append(try host.terminal(notices.dismissServerProvidedSuggestion(suggestion: a[1] as! String)))
            case "saved":
                let info = try host.first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.serverSuggestionInfo())?.get(ServerSuggestionInfo.self) })
                trace.append(info.map { info -> [Any] in
                    let links = info.items.map { item -> [Any] in
                        switch item.action {
                        case let .link(url): return interactiveLink(item.id, item.title, item.text, url)
                        }
                    }
                    return [info.legacyItems, links, info.dismissedIds]
                } as Any)
            case "seedPeerNotices":
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.updatePeerCachedData(peerIds: [peer()]) { _, _ in CachedChannelData().withUpdatedPendingSuggestions(a[2] as! [String]) }
                })
            case "peerShown": trace.append(try host.first(notices.getPeerSpecificServerProvidedSuggestions(peerId: peer())).map { $0.rawValue })
            case "peerDismiss": trace.append(try host.terminal(notices.dismissPeerSpecificServerProvidedSuggestion(peerId: peer(), suggestion: PeerSpecificServerProvidedSuggestion(rawValue: a[2] as! String)!)))
            case "peerSaved": trace.append(try host.first(account.postbox.transaction { ($0.getPeerCachedData(peerId: peer()) as? CachedChannelData)?.pendingSuggestions }) as Any)
            case "requests": trace.append(network.payloads(a[1] as! String).map { Array($0) })
            default: throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
