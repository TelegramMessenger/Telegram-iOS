#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func time(_ value: Int32) -> Any {
    abs(Int64(value) - Int64(Date().timeIntervalSince1970)) < 120 ? "now" : value
}

private func user(_ id: PeerId, bot: Bool = false) -> TelegramUser {
    TelegramUser(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 1000), firstName: "U", lastName: nil, username: nil, phone: nil, photo: [],
        botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func channel(_ id: PeerId, _ fields: [String: Any]) -> TelegramChannel {
    let linked = fields["monoforum"].map(peerId)
    let hash: TelegramPeerAccessHash? = fields["noHash"] == nil ? .personal(id.id._internalGetInt64Value() + 2000) : nil
    return TelegramChannel(id: id, accessHash: hash, title: "C", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: fields["left"] == nil ? .member : .left, info: .group(.init(flags: [])), flags: linked == nil ? [] : [.isMonoforum],
        restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: linked, linkedCommunityId: nil)
}

private func describe(_ participant: ChannelParticipant?) -> Any {
    guard let participant else { return NSNull() }
    switch participant {
    case let .creator(id, _, _):
        return ["creator", key(id)] as [Any]
    case let .member(id, invitedAt, adminInfo, banInfo, _, _):
        let ban: Any = opt(banInfo.map { [$0.rights.flags.rawValue, $0.rights.untilDate, key($0.restrictedBy), time($0.timestamp), $0.isMember] as [Any] })
        return ["member", key(id), time(invitedAt), opt(adminInfo.map { $0.rights.rights.rawValue }), ban] as [Any]
    }
}

private func describe(_ value: RenderedChannelParticipant?) -> Any {
    guard let value else { return NSNull() }
    return [describe(value.participant), key(value.peer.id),
        value.peers.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) },
        value.presences.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) }] as [Any]
}

private func events<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) throws -> Any {
    let expectation = XCTestExpectation(description: "terminal")
    let result = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        _ = result.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = result.modify { $0 + ["error \(error)"] }
        expectation.fulfill()
    }, completed: {
        _ = result.modify { $0 + ["done"] }
        expectation.fulfill()
    })
    defer { disposable.dispose() }
    guard XCTWaiter.wait(for: [expectation], timeout: 25) == .completed else {
        throw CocoaError(.featureUnsupported)
    }
    return result.with { $0 }
}

private func equality() -> [String: Any] {
    func member(_ id: Int64, _ date: Int32) -> RenderedChannelParticipant {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
        return RenderedChannelParticipant(participant: .member(id: peer, invitedAt: date, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: EnginePeer(user(peer)))
    }
    func inactive(_ id: Int64, _ date: Int32, _ count: Int32?) -> InactiveChannel {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
        return InactiveChannel(peer: EnginePeer(user(peer)), lastActivityDate: date, participantsCount: count)
    }
    let exceptions = NotificationExceptionsList(peers: [:], settings: [:])
    let birthday = TelegramBirthday(day: 3, month: 4, year: 1990)
    func entry(_ id: Int64, _ date: Int32) -> ChannelAdminEventLogEntry {
        let peer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))
        return ChannelAdminEventLogEntry(stableId: 1, headerStableId: 2, event: AdminLogEvent(id: id, peerId: peer, date: date, action: .changeTitle(prev: "a", new: "b")), peers: [:])
    }
    return [
        "participant": [member(1, 5) == member(1, 5), member(1, 5) == member(1, 6), member(1, 5) == member(2, 5)],
        "inactive": [inactive(1, 2, 3) == inactive(1, 2, 3), inactive(1, 2, 3) == inactive(2, 2, 3), inactive(1, 2, 3) == inactive(1, 4, 3), inactive(1, 2, 3) == inactive(1, 2, nil)],
        "exceptions": [exceptions == exceptions, exceptions == NotificationExceptionsList(peers: [:], settings: [:])],
        "birthday": [birthday == birthday, birthday == TelegramBirthday(day: 3, month: 4, year: 1990), birthday == TelegramBirthday(day: 5, month: 4, year: 1990),
            birthday == TelegramBirthday(day: 3, month: 5, year: 1990), birthday == TelegramBirthday(day: 3, month: 4, year: nil)],
        "logEntry": [entry(1, 5) == entry(1, 9), entry(1, 5) == entry(2, 5), entry(2, 4) < entry(1, 5), entry(1, 5) < entry(2, 4), entry(1, 5) < entry(2, 5), entry(2, 5) < entry(1, 5)]
    ]
}

private func news(_ steps: [[Any]]) -> [Any] {
    let account = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1000))
    let changes = ChannelInNewsLocalChanges()
    var results: [Any] = []
    for step in steps {
        let id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(int(step[1])))
        if step[0] as! String == "record" {
            changes.record(accountPeerId: account, channelId: id, isInNews: step[2] as! Bool, at: Double(int(step[3])))
        } else {
            results.append(opt(changes.localInNews(accountPeerId: account, channelId: id, at: Double(int(step[2])))))
        }
    }
    return results
}

func observeLinkedEngineSmallFlows(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, scripted in
        let engine = TelegramEngine(account: account)
        for (method, values) in input["replies"] as! [String: [[String: Any]]] {
            scripted.enqueue(method, values.map { value in
                if let error = value["error"] as? String {
                    return .rpcError(400, error)
                }
                return .value(Data(value["bytes"] as! [UInt8]))
            })
        }
        func write(_ body: @escaping (Transaction) -> Void) throws {
            _ = try host.terminal(account.postbox.transaction(body))
        }
        func read(_ body: @escaping (Transaction) -> Any) throws -> Any {
            try host.first(account.postbox.transaction(body))
        }
        func store(_ peer: Peer) throws {
            try write { $0.updatePeersInternal([peer], update: { _, updated in updated }) }
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "user":
                try store(user(peerId(a[1]), bot: a.count > 2 && a[2] as! Bool))
            case "group":
                try store(TelegramGroup(id: peerId(a[1]), title: "G", photo: [], participantCount: 3, role: .member, membership: .Member, flags: [],
                    defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 4))
            case "channel":
                try store(channel(peerId(a[1]), a[2] as! [String: Any]))
            case "secret":
                try store(TelegramSecretChat(id: peerId(a[1]), creationDate: 1, regularPeerId: peerId(a[2]), accessHash: 9, role: .creator, embeddedState: .terminated, messageAutoremoveTimeout: nil))
            case "presence":
                let id = peerId(a[1])
                let until = Int32(int(a[2]))
                try write { $0.updatePeerPresencesInternal(presences: [id: TelegramUserPresence(status: .present(until: until), lastActivity: 0)], merge: { _, updated in updated }) }
            case "cache":
                let id = peerId(a[1])
                let fields = a[2] as! [String: Any]
                func count(_ name: String) -> Int32? {
                    fields[name].map { Int32(int($0)) }
                }
                let data = CachedChannelData().withUpdatedParticipantsSummary(.init(memberCount: count("members"), adminCount: count("admins"), bannedCount: count("banned"), kickedCount: count("kicked")))
                try write { $0.updatePeerCachedData(peerIds: [id], update: { _, _ in data }) }
            case "cached":
                let id = peerId(a[1])
                trace.append(try read { opt($0.getPeerCachedData(peerId: id).map { String(describing: type(of: $0)) }) })
            case "counts":
                let id = peerId(a[1])
                trace.append(try read { transaction in
                    let summary = (transaction.getPeerCachedData(peerId: id) as! CachedChannelData).participantsSummary
                    return [opt(summary.memberCount), opt(summary.adminCount), opt(summary.bannedCount), opt(summary.kickedCount)] as [Any]
                })
            case "addAdmin":
                trace.append(try events(engine.peers.addGroupAdmin(peerId: peerId(a[1]), adminId: peerId(a[2]))) { _ in "value" })
            case "removeAdmin":
                trace.append(try events(engine.peers.removeGroupAdmin(peerId: peerId(a[1]), adminId: peerId(a[2]))) { _ in "value" })
            case "dropAdminRights":
                trace.append(try events(engine.peers.updateChannelAdminRights(peerId: peerId(a[1]), adminId: peerId(a[2]), rights: nil, rank: nil)) {
                    [describe($0.0), describe($0.1)] as [Any]
                })
            case "ban":
                let rights = TelegramChatBannedRights(flags: TelegramChatBannedRightsFlags(rawValue: Int32(int(a[3]))), untilDate: 0)
                trace.append(try events(engine.peers.updateChannelMemberBannedRights(peerId: peerId(a[1]), memberId: peerId(a[2]), rights: rights)) {
                    [describe($0.0), describe($0.1), $0.2] as [Any]
                })
            case "removeMember":
                let rights = TelegramChatBannedRights(flags: [.banReadMessages], untilDate: 0)
                trace.append(try events(engine.peers.removeChannelMember(peerId: peerId(a[1]), memberId: peerId(a[2]), rights: rights)) { _ in "value" })
            case "unread":
                let id = peerId(a[1])
                let count = Int32(int(a[2]))
                try write { $0.resetIncomingReadStates([id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 1, maxOutgoingReadId: 1, maxKnownId: 9, count: count, markedUnread: false)]]) }
            case "searched":
                _ = try host.terminal(engine.peers.addRecentlySearchedPeer(peerId: peerId(a[1])))
            case "recent":
                trace.append(try host.first(engine.peers.recentlySearchedPeers() |> map { peers -> Any in
                    peers.map { item -> Any in
                        var until: Any = NSNull()
                        if let presence = item.presence, case let .present(value) = presence.status {
                            until = value
                        }
                        return [key(item.peer.peerId), until, item.unreadCount, opt(item.subpeerSummary?.count)] as [Any]
                    }
                }))
            case "onlines":
                trace.append(try events(engine.peers.chatOnlineMembers(peerId: peerId(a[1]))) { $0 })
            case "suggest":
                let fields = a[2] as! [Any]
                let birthday = TelegramBirthday(day: Int32(int(fields[0])), month: Int32(int(fields[1])), year: (fields[2] as? NSNumber)?.int32Value)
                trace.append(try events(engine.peers.suggestBirthday(peerId: peerId(a[1]), birthday: birthday)) { _ in "value" })
            case "join":
                trace.append(try events(engine.peers.joinChannel(peerId: peerId(a[1]), hash: nil)) { result -> Any in
                    if case let .joined(participant) = result {
                        return ["joined", describe(participant)] as [Any]
                    }
                    return "other"
                })
            case "contactPhoto":
                trace.append(try events(engine.contacts.updateContactPhoto(peerId: peerId(a[1]), resource: nil, videoResource: nil, videoStartTimestamp: nil, markup: nil, mode: .custom,
                    mapResourceToAvatarSizes: { _, _ in .single([:]) })) { _ in "value" })
            case "news":
                trace.append(news(a[1] as! [[Any]]))
            case "equality":
                trace.append(equality())
            default:
                preconditionFailure()
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
