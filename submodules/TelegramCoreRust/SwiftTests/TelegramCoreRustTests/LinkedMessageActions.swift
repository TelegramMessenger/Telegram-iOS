#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private struct LinkedMessageActionReply: Decodable {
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

private struct LinkedMessageActionUser: Decodable {
    let id: Int64
    let accessHash: Int64?
    let name: String

    var user: TelegramUser {
        TelegramUser(
            id: PeerId(id), accessHash: accessHash.map { .personal($0) }, firstName: name, lastName: nil,
            username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            subscriberCount: nil, verificationIconFileId: nil
        )
    }
}

private struct LinkedMessageActionChannel: Decodable {
    let id: Int64
    let accessHash: Int64?
    let title: String
    let isGroup: Bool
    let flags: Int32
    let adminRights: Int32?
    let creationDate: Int32
    let version: Int32

    var channel: TelegramChannel {
        TelegramChannel(
            id: PeerId(id), accessHash: accessHash.map { .genericPublic($0) }, title: title, username: nil, photo: [],
            creationDate: creationDate, version: version, participationStatus: .member,
            info: isGroup ? .group(.init(flags: [])) : .broadcast(.init(flags: [])), flags: .init(rawValue: flags),
            restrictionInfo: nil, adminRights: adminRights.map { .init(rights: .init(rawValue: $0)) },
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: false, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil
        )
    }
}

private struct LinkedMessageActionChannelData: Decodable {
    let peer: Int64
    let about: String?
    let sendAs: Int64?
    let members: Int32?

    var data: CachedChannelData {
        CachedChannelData().withUpdatedAbout(about).withUpdatedSendAsPeerId(sendAs.map { PeerId($0) })
            .withUpdatedParticipantsSummary(.init(memberCount: members, adminCount: nil, bannedCount: nil, kickedCount: nil))
    }
}

private struct LinkedMessageActionCache: Decodable {
    let peer: Int64
    let live: Bool
    let data: CachedSendAsPeers
}

private struct LinkedMessageActionMessage: Decodable {
    let peer: Int64
    let namespace: Int32
    let id: Int32

    var messageId: MessageId {
        .init(peerId: PeerId(peer), namespace: namespace, id: id)
    }
}

private struct LinkedMessageActionSubject: Decodable {
    let kind: String
    let message: LinkedMessageActionMessage?
    let button: Int32?
    let url: String?
    let origin: String?

    func subject() throws -> MessageActionUrlSubject {
        switch kind {
        case "message":
            return try .message(id: linkedMessageActionRequire(message).messageId, buttonId: linkedMessageActionRequire(button))
        case "url":
            return try .url(url: linkedMessageActionRequire(url), inAppOrigin: origin)
        default: throw CocoaError(.featureUnsupported)
        }
    }
}

private struct LinkedMessageActionCall: Decodable {
    let op: String
    let message: LinkedMessageActionMessage?
    let game: Bool?
    let password: String?
    let data: [UInt8]?
    let subject: LinkedMessageActionSubject?
    let write: Bool?
    let phone: Bool?
    let code: String?
    let url: String?
    let peer: Int64?
    let peers: [Int64]?
    let live: Bool?
    let sendAs: Int64?

    var buffer: MemoryBuffer? {
        data.map { MemoryBuffer(data: Data($0)) }
    }
}

private struct LinkedMessageActionRequest: Decodable {
    let users: [LinkedMessageActionUser]
    let channels: [LinkedMessageActionChannel]
    let channelData: [LinkedMessageActionChannelData]
    let userData: [Int64]
    let sendAsCaches: [LinkedMessageActionCache]
    let replies: [String: [LinkedMessageActionReply]]
    let methods: [String]
    let actions: [LinkedMessageActionCall]
}

private func linkedMessageActionRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.coderReadCorrupt) }
    return value
}

private func linkedMessageActionJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedMessageActionError(_ value: MessageActionCallbackError) -> String {
    switch value {
    case .generic: return "generic"
    case .twoStepAuthMissing: return "missing"
    case let .twoStepAuthTooFresh(seconds): return "password-fresh/\(seconds)"
    case let .authSessionTooFresh(seconds): return "session-fresh/\(seconds)"
    case .limitExceeded: return "limit"
    case .requestPassword: return "request-password"
    case .invalidPassword: return "invalid-password"
    case .restricted: return "restricted"
    case .userBlocked: return "blocked"
    }
}

private func linkedMessageActionCallback(_ value: MessageActionCallbackResult) -> String {
    switch value {
    case .none: return "none"
    case let .alert(text): return "alert/\(text)"
    case let .toast(text): return "toast/\(text)"
    case let .url(url): return "url/\(url)"
    }
}

private func linkedMessageActionAuth(_ value: MessageActionUrlAuthResult) -> [String: Any] {
    switch value {
    case .default: return ["kind": "default"]
    case let .accepted(url): return ["kind": "accepted", "url": linkedMessageActionJSON(url)]
    case let .request(domain, bot, client, flags, codes, hint):
        let metadata = client.map { item -> [String: Any] in
            [
                "browser": item.browser, "platform": item.platform, "ip": item.ip, "region": item.region,
                "isApp": item.isApp, "appName": linkedMessageActionJSON(item.appName)
            ]
        }
        let userHint = hint.map { item -> [String: Any] in
            ["namespace": item.namespace._internalGetInt32Value(), "id": String(item.id._internalGetInt64Value())]
        }
        return [
            "kind": "request", "domain": domain, "bot": bot.id.toInt64(),
            "botName": linkedMessageActionJSON((bot as? TelegramUser)?.firstName), "client": linkedMessageActionJSON(metadata),
            "flags": flags.rawValue, "codes": linkedMessageActionJSON(codes), "hint": linkedMessageActionJSON(userHint)
        ]
    }
}

private func linkedMessageActionSendAs(_ item: SendAsPeer) -> [String: Any] {
    ["peer": item.peer.id.toInt64(), "subscribers": linkedMessageActionJSON(item.subscribers), "premium": item.isPremiumRequired]
}

private func linkedMessageActionCacheId(_ peer: Int64, live: Bool) -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: peer)
    let collection = live ? Namespaces.CachedItemCollection.cachedLiveStorySendAsPeers : Namespaces.CachedItemCollection.cachedSendAsPeers
    return ItemCacheEntryId(collectionId: collection, key: key)
}

private func linkedMessageActionSeed(_ request: LinkedMessageActionRequest, account: Account, host: OfflineAccountCase) throws {
    let users: [Peer] = request.users.map(\.user)
    let channels: [Peer] = request.channels.map(\.channel)
    let entries = try request.sendAsCaches.map { seed in
        (linkedMessageActionCacheId(seed.peer, live: seed.live), try linkedMessageActionRequire(CodableEntry(seed.data)))
    }
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: users + channels, update: { _, updated in updated })
        for seed in request.channelData {
            transaction.updatePeerCachedData(peerIds: [PeerId(seed.peer)]) { _, _ in seed.data }
        }
        for peer in request.userData {
            transaction.updatePeerCachedData(peerIds: [PeerId(peer)]) { _, _ in CachedUserData() }
        }
        for (id, entry) in entries {
            transaction.putItemCacheEntry(id: id, entry: entry)
        }
    })
}

private func linkedMessageActionRun(_ action: LinkedMessageActionCall, account: Account, host: OfflineAccountCase) throws -> Any {
    switch action.op {
    case "callback":
        let message = try linkedMessageActionRequire(action.message).messageId
        let game = try linkedMessageActionRequire(action.game)
        let signal = _internal_requestMessageActionCallback(account: account, messageId: message, isGame: game, password: action.password, data: action.buffer)
        return try host.first(signal |> map(linkedMessageActionCallback) |> `catch` { .single(linkedMessageActionError($0)) })
    case "passwordCheck":
        let message = try linkedMessageActionRequire(action.message).messageId
        let game = try linkedMessageActionRequire(action.game)
        let signal = _internal_requestMessageActionCallbackPasswordCheck(account: account, messageId: message, isGame: game, data: action.buffer)
        let outcome = Signal<String, MessageActionCallbackError> { subscriber in
            signal.start(error: subscriber.putError, completed: {
                subscriber.putNext("complete")
                subscriber.putCompletion()
            })
        }
        return try host.first(outcome |> `catch` { .single(linkedMessageActionError($0)) })
    case "requestAuth":
        let subject = try linkedMessageActionRequire(action.subject).subject()
        return linkedMessageActionAuth(try host.first(_internal_requestMessageActionUrlAuth(account: account, subject: subject)))
    case "acceptAuth":
        let subject = try linkedMessageActionRequire(action.subject).subject()
        let write = try linkedMessageActionRequire(action.write)
        let phone = try linkedMessageActionRequire(action.phone)
        let signal = _internal_acceptMessageActionUrlAuth(
            account: account, subject: subject, allowWriteAccess: write, sharePhoneNumber: phone, matchCode: action.code
        )
        return try host.first(signal |> map(linkedMessageActionAuth) |> `catch` { error -> Signal<[String: Any], NoError> in
            switch error {
            case .generic: return .single(["kind": "error", "error": "generic"])
            case .urlExpired: return .single(["kind": "error", "error": "expired"])
            }
        })
    case "matchCode":
        let url = try linkedMessageActionRequire(action.url)
        let code = try linkedMessageActionRequire(action.code)
        return try host.first(_internal_checkUrlAuthMatchCode(account: account, url: url, matchCode: code))
    case "declineAuth":
        return try host.terminal(_internal_declineUrlAuth(account: account, url: linkedMessageActionRequire(action.url)))
    case "sendAs":
        let peer = PeerId(try linkedMessageActionRequire(action.peer))
        let live = try linkedMessageActionRequire(action.live)
        let signal = live
            ? _internal_liveStorySendAsAvailablePeers(account: account, peerId: peer)
            : _internal_peerSendAsAvailablePeers(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, peerId: peer)
        return try host.first(signal).map(linkedMessageActionSendAs)
    case "cachedSendAs":
        let peer = PeerId(try linkedMessageActionRequire(action.peer))
        let live = try linkedMessageActionRequire(action.live)
        let signal = live
            ? _internal_cachedLiveStorySendAsAvailablePeers(account: account, peerId: peer)
            : _internal_cachedPeerSendAsAvailablePeers(account: account, peerId: peer)
        let versions = try host.first(signal |> map { [$0] } |> reduceLeft(value: [[SendAsPeer]](), f: +))
        return versions.map { $0.map(linkedMessageActionSendAs) }
    case "cache":
        let id = try linkedMessageActionCacheId(linkedMessageActionRequire(action.peer), live: linkedMessageActionRequire(action.live))
        return try host.first(account.postbox.transaction { transaction -> Any in
            guard let entry = transaction.retrieveItemCacheEntry(id: id)?.get(CachedSendAsPeers.self) else { return NSNull() }
            return [
                "peers": entry.peerIds.map { $0.toInt64() },
                "premium": entry.premiumRequiredPeerIds.map { $0.toInt64() }.sorted(),
                "timestamp": entry.timestamp
            ] as [String: Any]
        })
    case "saveSendAs":
        let peer = PeerId(try linkedMessageActionRequire(action.peer))
        let sendAs = PeerId(try linkedMessageActionRequire(action.sendAs))
        return try host.terminal(_internal_updatePeerSendAsPeer(account: account, peerId: peer, sendAs: sendAs))
    case "selection":
        let peer = PeerId(try linkedMessageActionRequire(action.peer))
        return try host.first(account.postbox.transaction { transaction -> Any in
            let data = transaction.getPeerCachedData(peerId: peer)
            if let channel = data as? CachedChannelData {
                return [
                    "kind": "channel", "about": linkedMessageActionJSON(channel.about),
                    "sendAs": linkedMessageActionJSON(channel.sendAsPeerId?.toInt64())
                ] as [String: Any]
            }
            if data is CachedUserData { return ["kind": "user"] }
            return NSNull()
        })
    case "chatTitles":
        let peers = try linkedMessageActionRequire(action.peers)
        return try host.first(account.postbox.transaction { transaction in
            peers.map { id -> Any in
                let peer = transaction.getPeer(PeerId(id))
                return linkedMessageActionJSON((peer as? TelegramChannel)?.title ?? (peer as? TelegramGroup)?.title)
            }
        })
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedMessageActions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let value = try JSONDecoder().decode(LinkedMessageActionRequest.self, from: JSONSerialization.data(withJSONObject: input))
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        try linkedMessageActionSeed(value, account: account, host: host)
        for (method, replies) in value.replies {
            engine.enqueue(method, replies.map(\.reply))
        }
        result["trace"] = try value.actions.map { try linkedMessageActionRun($0, account: account, host: host) }
        result["payloads"] = Dictionary(uniqueKeysWithValues: value.methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
