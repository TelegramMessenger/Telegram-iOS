#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msgfacadeRpcNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func msgfacadeRpcInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func msgfacadeRpcOptionalInt(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func msgfacadeRpcPeerId(_ value: Any?) -> PeerId {
    PeerId(msgfacadeRpcInt(value))
}

private func msgfacadeRpcId(_ peer: Any?, _ id: Any?, _ namespace: Int32 = 0) -> MessageId {
    MessageId(peerId: msgfacadeRpcPeerId(peer), namespace: namespace, id: Int32(msgfacadeRpcInt(id)))
}

private func msgfacadeRpcData(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func msgfacadeRpcPeer(_ fields: [String: Any]) -> Peer {
    let id = msgfacadeRpcPeerId(fields["id"])
    let raw = id.id._internalGetInt64Value()
    let kind = fields["kind"] as! String
    if kind == "user" || kind == "bot" {
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: kind == "bot" ? BotUserInfo(flags: [.canEdit], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    if kind == "secret" {
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: msgfacadeRpcPeerId(fields["user"]), accessHash: 5, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    }
    let info: TelegramChannelInfo = kind == "broadcast" ? .broadcast(.init(flags: [])) : .group(.init(flags: []))
    var flags = TelegramChannelFlags()
    if kind == "forum" { flags.insert(.isForum) }
    return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func msgfacadeRpcPoll(_ id: Int64, options: [String]) -> TelegramMediaPoll {
    TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: id), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q", textEntities: [], options: options.map { TelegramMediaPollOption(text: $0, entities: [], opaqueIdentifier: Data($0.utf8), date: nil, addedBy: nil) }, correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0, restrictToSubscribers: false, countries: [])
}

private func msgfacadeRpcRow(_ fields: [String: Any]) -> StoreMessage {
    var attributes: [MessageAttribute] = []
    var media: [Media] = []
    if let values = fields["reactions"] as? [[Any]] {
        let peers = values.map { value in
            ReactionsMessageAttribute.RecentPeer(value: .builtin(value[0] as! String), isLarge: false, isUnseen: false, isMy: false, peerId: msgfacadeRpcPeerId(value[1]), timestamp: 1)
        }
        var counts: [MessageReaction] = []
        for value in values {
            let reaction = MessageReaction.Reaction.builtin(value[0] as! String)
            if let index = counts.firstIndex(where: { $0.value == reaction }) {
                counts[index].count += 1
            } else {
                counts.append(MessageReaction(value: reaction, count: 1, chosenOrder: nil))
            }
        }
        attributes.append(ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: counts, recentPeers: peers, topPeers: []))
    }
    if fields["mention"] != nil {
        attributes.append(ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false))
    }
    if let options = fields["poll"] as? [String] {
        media.append(msgfacadeRpcPoll(77, options: options))
    }
    if fields["todo"] != nil {
        media.append(TelegramMediaTodo(flags: [], text: "T", textEntities: [], items: [.init(text: "a", entities: [], id: 1)], completions: []))
    }
    if fields["location"] != nil {
        media.append(TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: 60, liveProximityNotificationRadius: nil))
    }
    let author = msgfacadeRpcPeerId(fields["author"] ?? fields["peer"])
    return StoreMessage(id: msgfacadeRpcId(fields["peer"], fields["id"], Int32(msgfacadeRpcOptionalInt(fields["namespace"]) ?? 0)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: msgfacadeRpcOptionalInt(fields["thread"]), timestamp: Int32(msgfacadeRpcOptionalInt(fields["date"]) ?? 100),
        flags: StoreMessageFlags(rawValue: UInt32(msgfacadeRpcOptionalInt(fields["flags"]) ?? 0)),
        tags: MessageTags(rawValue: UInt32(msgfacadeRpcOptionalInt(fields["tags"]) ?? 0)),
        globalTags: fields["call"] != nil ? [.Calls] : [], localTags: [], forwardInfo: nil, authorId: author, text: fields["text"] as? String ?? "m", attributes: attributes, media: media)
}

private func msgfacadeRpcEnd<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) -> [String: Any] {
    let values = Atomic<[Any]>(value: [])
    let state = Atomic<String>(value: "pending")
    let ended = XCTestExpectation(description: "ended")
    let disposable = signal.start(next: { value in
        _ = values.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = state.swap(String(describing: error))
        ended.fulfill()
    }, completed: {
        _ = state.swap("done")
        ended.fulfill()
    })
    defer { disposable.dispose() }
    _ = XCTWaiter.wait(for: [ended], timeout: 5)
    return ["values": values.with { $0 }, "end": state.with { $0 }]
}

private func msgfacadeRpcUrlAuth(_ result: MessageActionUrlAuthResult) -> Any {
    switch result {
    case .default:
        return "default"
    case let .accepted(url):
        return ["accepted", msgfacadeRpcNull(url)] as [Any]
    case let .request(domain, bot, clientData, flags, matchCodes, userIdHint):
        return ["request", domain, bot.id.toInt64(), msgfacadeRpcNull(clientData.map { [$0.browser, $0.platform, $0.ip, $0.region] }), flags.rawValue, msgfacadeRpcNull(matchCodes), msgfacadeRpcNull(userIdHint?.toInt64())] as [Any]
    }
}

private func msgfacadeRpcSubject(_ value: [Any]) -> MessageActionUrlSubject {
    if value[0] as! String == "url" {
        return .url(url: value[1] as! String, inAppOrigin: value[2] as? String)
    }
    return .message(id: msgfacadeRpcId(value[1], value[2]), buttonId: Int32(msgfacadeRpcInt(value[3])))
}

private func msgfacadeRpcCallback(_ result: MessageActionCallbackResult) -> Any {
    switch result {
    case .none:
        return "none"
    case let .alert(text):
        return ["alert", text]
    case let .toast(text):
        return ["toast", text]
    case let .url(url):
        return ["url", url]
    }
}

func observeLinkedMsgfacadeRpc(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let messages = TelegramEngine(account: account).messages
        for (method, values) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "peers":
                let peers = (step[1] as! [[String: Any]]).map(msgfacadeRpcPeer)
                _ = try transaction { tx in
                    updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated })
                    for peer in peers where peer is TelegramSecretChat {
                        tx.setPeerChatState(peer.id, state: SecretChatState(role: .creator, embeddedState: .basicLayer, keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil))
                    }
                }
            case "rows":
                let rows = (step[1] as! [[String: Any]]).map(msgfacadeRpcRow)
                _ = try transaction { tx in tx.addMessages(rows, location: .Random) }
            case "upperRows":
                let rows = (step[1] as! [[String: Any]]).map(msgfacadeRpcRow)
                _ = try transaction { tx in tx.addMessages(rows, location: .UpperHistoryBlock) }
            case "clearCallHoles":
                _ = try transaction { tx in
                    tx.replaceGlobalMessageTagsHole(globalTags: .Calls, index: MessageIndex.absoluteUpperBound(), with: nil, messages: [])
                }
            case "counter":
                let kind: MessageCounterKind = step[1] as! String == "mention" ? .mention : (step[1] as! String == "reaction" ? .reaction : .pollVote)
                let key = MessageCounterKey(peerId: msgfacadeRpcPeerId(step[2]), threadId: nil, kind: kind)
                let ids = (step[4] as! [NSNumber]).map { $0.int32Value }
                _ = try transaction { tx in
                    tx.resetMessageCounter(key, holeUpperBound: Int32(msgfacadeRpcInt(step[3])), count: 1, confirmed: true, answerMessageIds: ids)
                }
            case "draft":
                let location = PeerAndThreadId(peerId: msgfacadeRpcPeerId(step[1]), threadId: msgfacadeRpcOptionalInt(step[2]))
                let attribute = TypingDraftMessageAttribute(randomId: 900, canStop: msgfacadeRpcInt(step[3]) != 0, keepOnStop: false, isStopped: false, blockGroups: [])
                _ = try transaction { tx in
                    tx.combineTypingDrafts(locations: [location], update: { _, _ in
                        (900, Namespaces.Message.Cloud, location.threadId, location.peerId, 100, "draft", [attribute], false)
                    })
                }
            case "typing":
                let peerId = msgfacadeRpcPeerId(step[1])
                let threadId = msgfacadeRpcOptionalInt(step[2])
                trace.append(msgfacadeRpcEnd(messages.stopIncomingTypingDraft(peerId: peerId, threadId: threadId), { _ in "value" }))
                trace.append(try transaction { tx -> Any in
                    msgfacadeRpcNull(tx.getCurrentTypingDraft(location: PeerAndThreadId(peerId: peerId, threadId: threadId)).map { $0.isStopped })
                })
            case "scheduledNow":
                let id = msgfacadeRpcId(step[1], step[2])
                trace.append(msgfacadeRpcEnd(messages.sendScheduledMessageNowInteractively(messageId: id), { _ in "value" }))
                trace.append(try transaction { tx -> Any in
                    tx.getPendingMessageAction(type: .sendScheduledMessageImmediately, id: id) is SendScheduledMessageImmediatelyAction
                })
            case "callbackCheck":
                let id = msgfacadeRpcId(step[1], step[2])
                let data = (step[4] as? String).map { MemoryBuffer(data: Data($0.utf8)) }
                trace.append(msgfacadeRpcEnd(messages.requestMessageActionCallbackPasswordCheck(messageId: id, isGame: msgfacadeRpcInt(step[3]) != 0, data: data), { _ in "value" }))
            case "callback":
                let id = msgfacadeRpcId(step[1], step[2])
                let data = (step[4] as? String).map { MemoryBuffer(data: Data($0.utf8)) }
                trace.append(msgfacadeRpcEnd(messages.requestMessageActionCallback(messageId: id, isGame: msgfacadeRpcInt(step[3]) != 0, password: nil, data: data), msgfacadeRpcCallback))
            case "urlRequest":
                trace.append(msgfacadeRpcEnd(messages.requestMessageActionUrlAuth(subject: msgfacadeRpcSubject(step[1] as! [Any])), msgfacadeRpcUrlAuth))
            case "urlAccept":
                trace.append(msgfacadeRpcEnd(messages.acceptMessageActionUrlAuth(subject: msgfacadeRpcSubject(step[1] as! [Any]), allowWriteAccess: msgfacadeRpcInt(step[2]) != 0, sharePhoneNumber: msgfacadeRpcInt(step[3]) != 0, matchCode: step[4] as? String), msgfacadeRpcUrlAuth))
            case "urlDecline":
                trace.append(msgfacadeRpcEnd(messages.declineUrlAuth(url: step[1] as! String), { _ in "value" }))
            case "urlMatch":
                trace.append(msgfacadeRpcEnd(messages.checkUrlAuthMatchCode(url: step[1] as! String, matchCode: step[2] as! String), { $0 }))
            case "search":
                let location = SearchMessagesLocation.peer(peerId: msgfacadeRpcPeerId(step[1]), fromId: nil, tags: nil, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                trace.append(msgfacadeRpcEnd(messages.searchMessages(location: location, query: step[2] as! String, state: nil, limit: 20), { result, _ in
                    [result.messages.map { $0.id.id }, result.totalCount, result.completed] as [Any]
                }))
            case "count":
                let location = SearchMessagesLocation.peer(peerId: msgfacadeRpcPeerId(step[1]), fromId: msgfacadeRpcOptionalInt(step[2]).map { PeerId($0) }, tags: nil, reactions: nil, threadId: msgfacadeRpcOptionalInt(step[3]), minDate: nil, maxDate: nil)
                trace.append(msgfacadeRpcEnd(messages.getSearchMessageCount(location: location, query: step[4] as! String), { msgfacadeRpcNull($0) }))
            case "hashtag":
                trace.append(msgfacadeRpcEnd(messages.searchHashtagPosts(hashtag: step[1] as! String, state: nil, limit: Int32(msgfacadeRpcInt(step[2]))), { result, _ in
                    [result.messages.map { $0.id.id }, result.totalCount, result.completed] as [Any]
                }))
            case "timestamp":
                trace.append(msgfacadeRpcEnd(messages.searchMessageIdByTimestamp(peerId: msgfacadeRpcPeerId(step[1]), threadId: msgfacadeRpcOptionalInt(step[2]), timestamp: Int32(msgfacadeRpcInt(step[3]))), { id in
                    msgfacadeRpcNull(id.map { [$0.peerId.toInt64(), $0.id] as [Any] })
                }))
            case "deleteAll":
                trace.append(msgfacadeRpcEnd(messages.deleteAllReactionsWithAuthor(peerId: msgfacadeRpcPeerId(step[1]), authorId: msgfacadeRpcPeerId(step[2])), { _ in "value" }))
            case "deleteOne":
                trace.append(msgfacadeRpcEnd(messages.deleteReaction(messageId: msgfacadeRpcId(step[1], step[2]), authorId: msgfacadeRpcPeerId(step[3])), { _ in "value" }))
            case "reactions":
                let id = msgfacadeRpcId(step[1], step[2])
                trace.append(try transaction { tx -> Any in
                    let attribute = tx.getMessage(id)!.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first!
                    let counts = attribute.reactions.map { reaction -> [Any] in
                        guard case let .builtin(value) = reaction.value else { return [] }
                        return [value, reaction.count]
                    }
                    return [counts, attribute.recentPeers.map { $0.peerId.toInt64() }] as [Any]
                })
            case "clearCalls":
                trace.append(msgfacadeRpcEnd(messages.clearCallHistory(forEveryone: msgfacadeRpcInt(step[1]) != 0), { _ in "value" }))
            case "clearHistory":
                let peerId = msgfacadeRpcPeerId(step[1])
                let type: InteractiveHistoryClearingType = step[2] as! String == "everyone" ? .forEveryone : .forLocalPeer
                trace.append(msgfacadeRpcEnd(messages.clearHistoryInteractively(peerId: peerId, threadId: nil, type: type), { _ in "value" }))
                trace.append(try transaction { tx -> Any in
                    var operations: [[Any]] = []
                    tx.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.CloudChatRemoveMessages, { entry in
                        if let operation = entry.contents as? CloudChatClearHistoryOperation {
                            operations.append([operation.topMessageId.id, operation.type == .forEveryone ? "everyone" : "local"])
                        }
                        return true
                    })
                    return operations
                })
            case "clearAuthor":
                trace.append(msgfacadeRpcEnd(messages.clearAuthorHistory(peerId: msgfacadeRpcPeerId(step[1]), memberId: msgfacadeRpcPeerId(step[2])), { _ in "value" }))
            case "top":
                let peerId = msgfacadeRpcPeerId(step[1])
                trace.append(try transaction { tx -> Any in
                    msgfacadeRpcNull(tx.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Local).map { tx.getMessage($0)!.text })
                })
            case "history":
                let peerId = msgfacadeRpcPeerId(step[1])
                trace.append(try transaction { tx -> Any in
                    var result: [[Any]] = []
                    tx.scanTopMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, limit: 100, { message in
                        result.append([message.id.id, message.text])
                        return true
                    })
                    return result
                })
            case "editLive":
                let id = msgfacadeRpcId(step[1], step[2])
                trace.append(msgfacadeRpcEnd(messages.requestEditLiveLocation(messageId: id, stop: true, coordinate: nil, heading: nil, proximityNotificationRadius: nil, extendPeriod: nil), { _ in "value" }))
            case "screenshot":
                let peerId = msgfacadeRpcPeerId(step[1])
                trace.append(msgfacadeRpcEnd(messages.addSecretChatMessageScreenshot(peerId: peerId), { _ in "value" }))
                trace.append(try transaction { tx -> Any in
                    msgfacadeRpcNull(tx.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Local).map { id -> [Bool] in
                        tx.getMessage(id)!.media.map { media -> Bool in
                            (media as? TelegramMediaAction)?.action == .historyScreenshot
                        }
                    })
                })
            case "forwardGame":
                trace.append(msgfacadeRpcEnd(messages.forwardGameWithScore(messageId: msgfacadeRpcId(step[1], step[2]), to: msgfacadeRpcPeerId(step[3]), threadId: msgfacadeRpcOptionalInt(step[4]), as: msgfacadeRpcOptionalInt(step[5]).map { PeerId($0) }), { _ in "value" }))
            case "sendGame":
                trace.append(msgfacadeRpcEnd(messages.sendBotGame(botPeerId: msgfacadeRpcPeerId(step[1]), game: step[2] as! String, to: msgfacadeRpcPeerId(step[3]), threadId: msgfacadeRpcOptionalInt(step[4])), { _ in "value" }))
            case "resetDiscussion":
                trace.append(msgfacadeRpcEnd(messages.debugResetDiscussionCaches(posts: [(username: step[1] as! String, postId: 5)], dropPosts: true), { _ in "value" }))
            case "resetForum":
                trace.append(msgfacadeRpcEnd(messages.debugResetForumHistory(usernames: [step[1] as! String]), { _ in "value" }))
            case "invite":
                trace.append(msgfacadeRpcEnd(messages.inviteUsersToBot(botPeerId: msgfacadeRpcPeerId(step[1]), userPeerIds: (step[2] as! [NSNumber]).map { PeerId($0.int64Value) }), { _ in "value" }))
            case "startBot":
                trace.append(msgfacadeRpcEnd(messages.requestStartBot(botPeerId: msgfacadeRpcPeerId(step[1]), payload: step[2] as? String), { _ in "value" }))
            case "startBotGroup":
                trace.append(msgfacadeRpcEnd(messages.requestStartBotInGroup(botPeerId: msgfacadeRpcPeerId(step[1]), groupPeerId: msgfacadeRpcPeerId(step[2]), payload: step[3] as? String), { result in
                    switch result {
                    case .none:
                        return "none"
                    case .channelParticipant:
                        return "participant"
                    }
                }))
            case "markAll":
                trace.append(msgfacadeRpcEnd(messages.markAllChatsAsRead(), { _ in "value" }))
            case "selectPoll":
                trace.append(msgfacadeRpcEnd(messages.requestMessageSelectPollOption(messageId: msgfacadeRpcId(step[1], step[2]), opaqueIdentifiers: (step[3] as! [String]).map { Data($0.utf8) }), { poll in
                    msgfacadeRpcNull(poll.map { $0.text })
                }))
            case "closePoll":
                trace.append(msgfacadeRpcEnd(messages.requestClosePoll(messageId: msgfacadeRpcId(step[1], step[2])), { _ in "value" }))
            case "addOption":
                trace.append(msgfacadeRpcEnd(messages.addPollOption(messageId: msgfacadeRpcId(step[1], step[2]), text: step[3] as! String), { _ in "value" }))
            case "deleteOption":
                trace.append(msgfacadeRpcEnd(messages.deletePollOption(messageId: msgfacadeRpcId(step[1], step[2]), opaqueIdentifier: Data((step[3] as! String).utf8)), { _ in "value" }))
            case "pollResults":
                let context = messages.pollResults(messageId: msgfacadeRpcId(step[1], step[2]), poll: msgfacadeRpcPoll(77, options: step[3] as! [String]))
                let loaded = context.state |> filter { state in
                    state.options.values.allSatisfy { !$0.isLoadingMore }
                } |> take(1)
                trace.append(msgfacadeRpcEnd(loaded, { state in
                    state.options.map { key, value in [String(data: key, encoding: .utf8)!, value.peers.count, value.count, value.canLoadMore] as [Any] }
                }))
            case "todo":
                trace.append(msgfacadeRpcEnd(messages.requestUpdateTodoMessageItems(messageId: msgfacadeRpcId(step[1], step[2]), completedIds: (step[3] as! [NSNumber]).map { $0.int32Value }, incompletedIds: (step[4] as! [NSNumber]).map { $0.int32Value }), { _ in "value" }))
            case "appendTodo":
                trace.append(msgfacadeRpcEnd(messages.appendTodoMessageItems(messageId: msgfacadeRpcId(step[1], step[2]), items: [TelegramMediaTodo.Item(text: step[3] as! String, entities: [], id: Int32(msgfacadeRpcInt(step[4])))]), { _ in "value" }))
            case "todoState":
                let id = msgfacadeRpcId(step[1], step[2])
                trace.append(try transaction { tx -> Any in
                    let todo = tx.getMessage(id)!.media.compactMap { $0 as? TelegramMediaTodo }.first!
                    return [todo.items.map { [$0.id, $0.text] as [Any] }, todo.completions.map { [$0.id, $0.completedBy.toInt64(), $0.date > 1_000_000_000] as [Any] }] as [Any]
                })
            case "earliest":
                let kind = step[1] as! String
                let peerId = msgfacadeRpcPeerId(step[2])
                let signal: Signal<EarliestUnseenPersonalMentionMessageResult, NoError>
                let tag: PeerOperationLogTag
                switch kind {
                case "mention":
                    signal = messages.earliestUnseenPersonalMentionMessage(peerId: peerId, threadId: nil)
                    tag = OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages
                case "reaction":
                    signal = messages.earliestUnseenPersonalReactionMessage(peerId: peerId, threadId: nil)
                    tag = OperationLogTags.SynchronizeMarkAllUnseenReactions
                default:
                    signal = messages.earliestUnseenPollVoteMessage(peerId: peerId, threadId: nil)
                    tag = OperationLogTags.SynchronizeMarkAllUnseenPollVotes
                }
                trace.append(msgfacadeRpcEnd(signal |> take(1), { result in
                    switch result {
                    case let .result(id):
                        return msgfacadeRpcNull(id.map { $0.id })
                    case .loading:
                        return "loading"
                    }
                }))
                var count = 0
                let expected = Int(msgfacadeRpcInt(step[3]))
                for _ in 0 ..< (expected == 0 ? 20 : 200) {
                    count = try transaction { tx -> Int in
                        var count = 0
                        tx.operationLogEnumerateEntries(peerId: peerId, tag: tag, { _ in
                            count += 1
                            return true
                        })
                        return count
                    }
                    if expected != 0 && count == expected {
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.02)
                }
                trace.append(count)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            payloads[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "payloads": payloads]
}
#endif
