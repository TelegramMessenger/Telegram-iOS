#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func botNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func botPeerId(_ value: Any?) -> PeerId {
    PeerId(botNumber(value))
}

private func botMessageId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func botData(_ value: Any?) -> Data? {
    (value as? String).map { Data($0.utf8) }
}

private func botPeer(_ fields: Fields) -> Peer {
    let id = botPeerId(fields["id"])
    let raw = id.id._internalGetInt64Value()
    if id.namespace == Namespaces.Peer.CloudGroup {
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    }
    if id.namespace == Namespaces.Peer.CloudChannel {
        return TelegramChannel(id: id, accessHash: .personal(raw + 200), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    }
    let info = (fields["bot"] as? NSNumber).map { BotUserInfo(flags: BotUserInfoFlags(rawValue: $0.int32Value), inlinePlaceholder: nil) }
    let deleted = fields["deleted"] as? Bool == true
    return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: deleted ? nil : "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: info, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func botOutcome<T, E>(_ host: OfflineAccountCase, _ signal: Signal<T, E>, completes: Bool, pending: inout [Disposable], _ describe: @escaping (T) -> Any) -> Any {
    let values = Atomic<[Any]>(value: [])
    let terminal = Atomic<Any?>(value: nil)
    let finished = completes ? host.expectation(description: "Signal finished") : nil
    finished?.assertForOverFulfill = false
    pending.append(signal.start(next: { value in
        let described = describe(value)
        let _ = values.modify { $0 + [described] }
    }, error: { error in
        let _ = terminal.swap("error \(error)")
        finished?.fulfill()
    }, completed: {
        let _ = terminal.swap("done")
        finished?.fulfill()
    }))
    if let finished {
        host.wait(for: [finished], timeout: 5.0)
    } else {
        usleep(400000)
    }
    return [values.with { $0 }, terminal.with { $0 } ?? "pending"] as [Any]
}

private func botReportResult(_ result: ReportContentResult) -> Any {
    switch result {
    case let .options(title, options):
        return ["options", title, options.map { [$0.text, Array($0.option)] as [Any] }] as [Any]
    case let .addComment(optional, option):
        return ["addComment", optional, Array(option)] as [Any]
    case .reported:
        return ["reported"]
    }
}

private func botAdResult(_ result: ReportAdMessageResult) -> Any {
    switch result {
    case let .options(title, options):
        return ["options", title, options.map { [$0.text, Array($0.option)] as [Any] }] as [Any]
    case .adsHidden:
        return ["adsHidden"]
    case .reported:
        return ["reported"]
    }
}

private func botReportSubject(_ action: Fields) -> ReportContentSubject {
    if let ids = action["messages"] as? [Any] {
        return .messages(ids.map(botMessageId))
    }
    if let stories = action["stories"] as? [NSNumber] {
        return .stories(botPeerId(action["peer"]), stories.map { $0.int32Value })
    }
    return .peer(botPeerId(action["peer"]), sourceMessageId: action["source"].map(botMessageId))
}

private func botQueryType(_ value: Fields) -> BotWidgetQueryType {
    var wallet: EngineUserWallet?
    if let fields = value["wallet"] as? Fields {
        var signing: BotWidgetUserWallet.Signing?
        if let key = botData(fields["key"]) {
            signing = BotWidgetUserWallet.Signing(publicKey: key, stateInit: botData(fields["state"])!)
        }
        wallet = EngineUserWallet(address: fields["address"] as! String, balance: botNumber(fields["balance"]), signing: signing)
    }
    switch value["kind"] as! String {
    case "sign":
        return .signData(wallet: wallet!, json: value["json"] as! String)
    case "sent":
        return .sentTransaction(wallet: wallet!, msgHash: value["hash"] as! String)
    default:
        return .data(withWallet: value["withWallet"] as? Bool == true)
    }
}

func observeLinkedMessagesBotRequests(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: Fields = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                if let failure = value as? Fields { return .rpcError(Int32(botNumber(failure["code"])), failure["error"] as! String) }
                return .value(Data(value as! [UInt8]))
            })
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [Fields] ?? []).map(botPeer), update: { _, updated in updated })
            for message in input["messages"] as? [Fields] ?? [] {
                let id = botMessageId(message["id"])
                var attributes: [MessageAttribute] = []
                if let receiver = message["ephemeral"] as? NSNumber {
                    attributes.append(EphemeralMessageAttribute(receiverId: receiver.int64Value))
                }
                let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId.namespace == Namespaces.Peer.CloudUser ? id.peerId : nil, text: "stored", attributes: attributes, media: [])], location: .UpperHistoryBlock)
            }
            return true
        })
        let messages = TelegramEngine(account: account).messages
        var pending: [Disposable] = []
        defer {
            pending.forEach { $0.dispose() }
        }
        for action in input["actions"] as? [Fields] ?? [] {
            let completes = action["pending"] as? Bool != true
            switch action["do"] as! String {
            case "report":
                trace.append(botOutcome(host, messages.reportContent(subject: botReportSubject(action), option: botData(action["option"]), message: action["comment"] as? String), completes: completes, pending: &pending, botReportResult))
            case "reportAd":
                trace.append(botOutcome(host, messages.reportAdMessage(opaqueId: botData(action["id"])!, option: botData(action["option"])), completes: completes, pending: &pending, botAdResult))
            case "invite":
                let users = (action["users"] as! [Any]).map(botPeerId)
                trace.append(botOutcome(host, messages.inviteUsersToBot(botPeerId: botPeerId(action["bot"]), userPeerIds: users), completes: completes, pending: &pending, { _ in "invited" }))
            case "start":
                trace.append(botOutcome(host, messages.requestStartBot(botPeerId: botPeerId(action["bot"]), payload: action["payload"] as? String), completes: completes, pending: &pending, { _ in "value" }))
            case "startInGroup":
                trace.append(botOutcome(host, messages.requestStartBotInGroup(botPeerId: botPeerId(action["bot"]), groupPeerId: botPeerId(action["group"]), payload: action["payload"] as? String), completes: completes, pending: &pending, { result -> Any in
                    switch result {
                    case .none:
                        return "none"
                    case let .channelParticipant(rendered):
                        return ["participant", rendered.participant.peerId.toInt64(), rendered.peer.id.toInt64(), rendered.peers.keys.map { $0.toInt64() }.sorted(), rendered.presences.count] as [Any]
                    }
                }))
            case "history":
                let peerId = botPeerId(action["peer"])
                trace.append(try host.first(account.postbox.transaction { transaction -> [[Any]] in
                    var result: [[Any]] = []
                    transaction.withAllMessages(peerId: peerId, { message in
                        result.append([message.id.namespace, message.text, message.flags.contains(.Incoming), message.attributes.contains(where: { $0 is OutgoingMessageInfoAttribute })])
                        return true
                    })
                    return result
                }))
            case "prepared":
                trace.append(botOutcome(host, messages.getPreparedInlineMessage(botId: botPeerId(action["bot"]), id: action["id"] as! String), completes: completes, pending: &pending, { value -> Any in
                    guard let value else {
                        return NSNull()
                    }
                    var message = "other"
                    if case let .text(text, _, _, _, _, _) = value.result.message {
                        message = text
                    }
                    return [value.botId.toInt64(), value.queryId, value.result.queryId, value.result.id, value.result.type, value.result.title ?? NSNull() as Any, message, value.peerTypes.rawValue] as [Any]
                }))
            case "storedUsers":
                let ids = (action["users"] as! [Any]).map(botPeerId)
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    ids.map { id -> Any in (transaction.getPeer(id) as? TelegramUser)?.firstName ?? NSNull() as Any }
                }))
            case "checkDownload":
                let name = String(repeating: "n", count: Int(botNumber(action["nameLength"]))) + (action["name"] as? String ?? "")
                let url = (action["url"] as? String ?? "") + String(repeating: "u", count: Int(botNumber(action["urlLength"])))
                trace.append(botOutcome(host, messages.checkBotDownload(botId: botPeerId(action["bot"]), fileName: name, url: url), completes: completes, pending: &pending, { $0 }))
            case "game":
                trace.append(botOutcome(host, messages.sendBotGame(botPeerId: botPeerId(action["bot"]), game: action["game"] as! String, to: botPeerId(action["to"]), threadId: (action["thread"] as? NSNumber)?.int64Value), completes: completes, pending: &pending, { _ in "value" }))
            case "forwardGame":
                trace.append(botOutcome(host, messages.forwardGameWithScore(messageId: botMessageId(action["message"]), to: botPeerId(action["to"]), threadId: (action["thread"] as? NSNumber)?.int64Value, as: action["as"].map(botPeerId)), completes: completes, pending: &pending, { _ in "value" }))
            case "widget":
                let data = botData(action["data"]) ?? Data()
                let signal: Signal<Data?, BotWidgetQueryError>
                if let timeout = action["timeout"] as? NSNumber {
                    signal = _internal_requestBotWidgetQueryAnswer(postbox: account.postbox, network: account.network, messageId: botMessageId(action["message"]), data: data, timeout: timeout.doubleValue)
                } else if let query = action["query"] as? Fields {
                    signal = messages.requestBotWidgetQueryAnswer(messageId: botMessageId(action["message"]), queryType: botQueryType(query), data: data)
                } else {
                    signal = messages.requestBotWidgetQueryAnswer(messageId: botMessageId(action["message"]), data: data)
                }
                trace.append(botOutcome(host, signal, completes: completes, pending: &pending, { value -> Any in value.map { Array($0) } as Any? ?? NSNull() as Any }))
            default:
                trace.append("unknown")
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
