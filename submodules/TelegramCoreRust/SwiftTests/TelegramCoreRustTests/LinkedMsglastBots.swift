#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func botsData(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func botsPeerId(_ value: Any?) -> PeerId {
    PeerId((value as! NSNumber).int64Value)
}

private func botsPeer(_ fields: Fields) -> Peer {
    let id = botsPeerId(fields["id"])
    let raw = id.id._internalGetInt64Value()
    let hashed = fields["hash"] as! Bool
    switch fields["kind"] as! String {
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "channel":
        return TelegramChannel(id: id, accessHash: hashed ? .personal(raw + 2000) : nil, title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case let kind:
        let botInfo: BotUserInfo?
        switch kind {
        case "bot": botInfo = BotUserInfo(flags: [], inlinePlaceholder: nil)
        case "ownBot": botInfo = BotUserInfo(flags: [.canEdit], inlinePlaceholder: nil)
        default: botInfo = nil
        }
        return TelegramUser(id: id, accessHash: hashed ? .personal(raw + 1000) : nil, firstName: kind == "deleted" ? nil : "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: botInfo, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func botsEvents<T, E>(_ signal: Signal<T, E>, seconds: Double = 20, _ describe: @escaping (T) -> Any) -> [Any] {
    let done = DispatchSemaphore(value: 0)
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        let described = describe(value)
        _ = events.modify { $0 + [described] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error)]] }
        done.signal()
    }, completed: {
        _ = events.modify { $0 + ["completed"] }
        done.signal()
    })
    defer { disposable.dispose() }
    _ = done.wait(timeout: .now() + seconds)
    return events.with { $0 }
}

func observeLinkedMsglastBots(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(botsData(value))
            })
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as! [Fields]).map(botsPeer), update: { _, updated in updated })
            for message in input["messages"] as? [[NSNumber]] ?? [] {
                let id = MessageId(peerId: PeerId(message[0].int64Value), namespace: Namespaces.Message.Cloud, id: message[1].int32Value)
                let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "game", attributes: [], media: [])], location: .UpperHistoryBlock)
            }
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
            return true
        })
        account.stateManager.reset()
        let messages = TelegramEngine(account: account).messages
        for action in input["actions"] as! [Fields] {
            switch action["do"] as! String {
            case "errors":
                trace.append((action["names"] as! [String]).map { String(describing: InviteUsersToBotError(rpcError: $0)) })
            case "canInvite":
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    let ids = (action["peers"] as! [Any]).map(botsPeerId)
                    return [botInviteRecipientLimit, canInviteUsersToBot(nil)] + ids.map { canInviteUsersToBot(transaction.getPeer($0)) as Any }
                }))
            case "invite":
                let users = (action["users"] as! [Any]).map(botsPeerId)
                trace.append(botsEvents(messages.inviteUsersToBot(botPeerId: botsPeerId(action["bot"]), userPeerIds: users)) { _ in "invited" })
            case "start":
                let seconds = action["seconds"] as? Double ?? 20
                trace.append(botsEvents(messages.requestStartBot(botPeerId: botsPeerId(action["bot"]), payload: action["payload"] as? String), seconds: seconds) { _ in "value" })
            case "startInGroup":
                trace.append(botsEvents(messages.requestStartBotInGroup(botPeerId: botsPeerId(action["bot"]), groupPeerId: botsPeerId(action["group"]), payload: action["payload"] as? String)) { result -> Any in
                    switch result {
                    case .none:
                        return "none"
                    case let .channelParticipant(rendered):
                        return ["participant", rendered.participant.peerId.toInt64(), rendered.peer.id.toInt64(), rendered.peers.keys.map { $0.toInt64() }.sorted(), rendered.presences.count] as [Any]
                    }
                })
            case "game":
                let thread = (action["thread"] as? NSNumber)?.int64Value
                trace.append(botsEvents(messages.sendBotGame(botPeerId: botsPeerId(action["bot"]), game: action["game"] as! String, to: botsPeerId(action["to"]), threadId: thread)) { _ in "value" })
            case "forward":
                let source = action["message"] as! [NSNumber]
                let messageId = MessageId(peerId: PeerId(source[0].int64Value), namespace: Namespaces.Message.Cloud, id: source[1].int32Value)
                let thread = (action["thread"] as? NSNumber)?.int64Value
                let sendAs = (action["as"] as? NSNumber).map { PeerId($0.int64Value) }
                trace.append(botsEvents(messages.forwardGameWithScore(messageId: messageId, to: botsPeerId(action["to"]), threadId: thread, as: sendAs)) { _ in "value" })
            case "localMessage":
                let peerId = botsPeerId(action["peer"])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let id = transaction.getTopPeerMessageId(peerId: peerId, namespace: Namespaces.Message.Local), let message = transaction.getMessage(id) else {
                        return NSNull()
                    }
                    return [message.text, message.flags.contains(.Incoming), message.author?.id.toInt64() ?? NSNull() as Any, message.media.count] as [Any]
                }))
            case "awaitUsername":
                let peerId = botsPeerId(action["peer"])
                let expected = action["name"] as! String
                let username: () throws -> String = {
                    try host.first(account.postbox.transaction { transaction in (transaction.getPeer(peerId) as? TelegramUser)?.usernames.first?.username ?? "" })
                }
                let deadline = Date().addingTimeInterval(20)
                var found = try username()
                while found != expected && Date() < deadline {
                    usleep(20000)
                    found = try username()
                }
                trace.append(found)
            default:
                trace.append("unknown")
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
