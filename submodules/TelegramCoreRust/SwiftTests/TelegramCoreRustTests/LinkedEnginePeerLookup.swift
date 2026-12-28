#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private typealias Fields = [String: Any]

private func outcome<T, E>(_ signal: Signal<T, E>, seconds: TimeInterval = 5, _ value: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error)] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: seconds) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func makePeer(_ fields: Fields) throws -> Peer {
    let id = peerId(fields["id"]!)
    let name = fields["name"] as? String ?? ""
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        let bot = fields["bot"] as? Bool ?? false
        return TelegramUser(id: id, accessHash: (fields["hash"] as? Int64).map { .personal($0) }, firstName: name,
            lastName: nil, username: fields["username"] as? String, phone: nil, photo: [], botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        let migrated = (fields["migrated"] as? [Int64]).map { TelegramGroupToChannelMigrationReference(peerId: peerId($0), accessHash: 1) }
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 2, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: migrated, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        let broadcast = fields["broadcast"] as? Bool ?? false
        return TelegramChannel(id: id, accessHash: .personal(fields["hash"] as? Int64 ?? 1), title: name, username: fields["username"] as? String, photo: [],
            creationDate: 1, version: 1, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
            flags: (fields["monoforum"] as? Bool ?? false) ? [.isMonoforum] : [],
            restrictionInfo: nil, adminRights: (fields["admin"] as? Bool ?? false) ? TelegramChatAdminRights(rights: [.canPostMessages]) : nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
    case Namespaces.Peer.SecretChat:
        let state: SecretChatEmbeddedPeerState
        switch fields["state"] as? String ?? "active" {
        case "handshake": state = .handshake
        case "terminated": state = .terminated
        default: state = .active
        }
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: peerId(fields["user"]!), accessHash: 1,
            role: .creator, embeddedState: state, messageAutoremoveTimeout: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func describe(_ peer: EnginePeer?) -> Any {
    guard let peer else { return NSNull() }
    let raw = peer._asPeer()
    var result: [Any] = [key(peer.id), raw.debugDisplayTitle]
    if let user = raw as? TelegramUser {
        result.append(opt(user.addressName))
    } else if let channel = raw as? TelegramChannel {
        if case .broadcast = channel.info {
            result.append("broadcast")
        } else {
            result.append("group")
        }
    }
    return result
}

private func found(_ values: [FoundPeer]) -> Any {
    values.map { [describe($0.peer), opt($0.subscribers)] as [Any] }
}

private func scope(_ value: String) throws -> TelegramSearchPeersScope {
    switch value {
    case "everywhere": return .everywhere
    case "channels": return .channels
    case "groups": return .groups
    case "privateChats": return .privateChats
    case "bots": return .bots
    case "globalPosts": return .globalPosts(allowPaidStars: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func category(_ value: [Any], channel: PeerId) throws -> ChannelMembersCategory {
    let filter: ChannelMembersCategoryFilter = (value.count > 1 ? value[1] as? String : nil).map { .search($0) } ?? .all
    switch value[0] as! String {
    case "recent": return .recent(filter)
    case "admins": return .admins
    case "contacts": return .contacts(filter)
    case "bots": return .bots(filter)
    case "restricted": return .restricted(filter)
    case "banned": return .banned(filter)
    case "mentions":
        let thread = (value.count > 2 ? value[2] as? Int32 : nil).map { MessageId(peerId: channel, namespace: Namespaces.Message.Cloud, id: $0) }
        return .mentions(threadId: thread, filter: filter)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func members(_ values: [RenderedChannelParticipant]?) -> Any {
    guard let values else { return NSNull() }
    return values.map { [describe($0.peer), $0.peers.keys.map { $0.toInt64() }.sorted(), $0.presences.count] as [Any] }
}

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    let peers = engine.peers
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        try host.terminal(account.postbox.transaction(body))
    }
    func read(_ body: @escaping (Transaction) -> Any) throws -> Any {
        try host.first(account.postbox.transaction(body))
    }
    switch a[0] as! String {
    case "seed":
        let records = try (a[1] as! [Fields]).map(makePeer)
        return try write { updatePeersCustom(transaction: $0, peers: records, update: { _, updated in updated }) }
    case "peer":
        let id = peerId(a[1])
        return try read { describe($0.getPeer(id).flatMap(EnginePeer.init)) }
    case "support":
        return outcome(peers.supportPeerId()) { opt($0.map(key)) }
    case "inactive":
        return outcome(peers.inactiveChannelList()) { list in
            list.map { [describe($0.peer), $0.lastActivityDate, opt($0.participantsCount)] as [Any] }
        }
    case "findChannel":
        return outcome(peers.findChannelById(channelId: a[1] as! Int64)) { describe($0) }
    case "resolveName":
        return outcome(peers.resolvePeerByName(name: a[1] as! String, referrer: a[2] as? String, ageLimit: a[3] as! Int32)) { result in
            switch result {
            case .progress: return "progress"
            case let .result(peer): return ["result", describe(peer)] as [Any]
            }
        }
    case "resolvePhone":
        return outcome(peers.resolvePeerByPhone(phone: a[1] as! String, ageLimit: a[2] as! Int32)) { describe($0) }
    case "cachedName", "cachedPhone":
        let name = a[1] as! String
        let id = (a[2] as? [Int64]).map { peerId($0) }
        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970) + (a[3] as! Int32)
        let isName = a[0] as! String == "cachedName"
        return try write { transaction in
            if isName {
                transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.resolvedByNamePeers, key: CachedResolvedByNamePeer.key(name: name)),
                    entry: CodableEntry(CachedResolvedByNamePeer(peerId: id, timestamp: timestamp))!)
            } else {
                transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.resolvedByPhonePeers, key: CachedResolvedByPhonePeer.key(name: name)),
                    entry: CodableEntry(CachedResolvedByPhonePeer(peerId: id, timestamp: timestamp))!)
            }
        }
    case "updatedRemote":
        return outcome(peers.updatedRemotePeer(peer: .user(id: a[1] as! Int64, accessHash: a[2] as! Int64))) { describe($0) }
    case "search":
        return outcome(_internal_searchPeers(accountPeerId: account.peerId, postbox: account.postbox, network: account.network,
            query: a[1] as! String, scope: try scope(a[2] as! String))) { [found($0.0), found($0.1)] as [Any] }
    case "savedSearch":
        return outcome(_internal_searchLocalSavedMessagesPeers(account: account, peerId: account.peerId, query: a[1] as! String, indexNameMapping: [:])) { $0.map { describe($0) } }
    case "author":
        let raw = a[1] as! [Int64]
        let id = EngineMessage.Id(peerId: peerId([raw[0], raw[1]]), namespace: Int32(raw[2]), id: Int32(raw[3]))
        return outcome(_internal_requestMessageAuthor(account: account, id: id)) { describe($0) }
    case "groupData":
        let id = peerId(a[1])
        let members = (a[2] as! [[Int64]]).map { GroupParticipant.member(id: peerId($0), invitedBy: account.peerId, invitedAt: 1, rank: nil) }
        return try write { $0.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in CachedGroupData().withUpdatedParticipants(CachedGroupParticipants(participants: members, version: 1)) }) }
    case "presence":
        let id = peerId(a[1])
        return try write { $0.updatePeerPresencesInternal(presences: [id: TelegramUserPresence(status: .present(until: 9), lastActivity: 1)], merge: { _, updated in updated }) }
    case "searchMembers":
        return outcome(peers.searchGroupMembers(peerId: peerId(a[1]), query: a[2] as! String), seconds: a.count > 3 ? 0.5 : 5) { $0.map { describe($0) } }
    case "members":
        let id = peerId(a[1])
        return outcome(peers.channelMembers(peerId: id, category: try category(a[2] as! [Any], channel: id), offset: a[3] as! Int32, limit: a[4] as! Int32, hash: a[5] as! Int64)) { members($0) }
    case "adPeers":
        return outcome(peers.searchAdPeers(query: a[1] as! String)) { list in
            list.map { [Array($0.opaqueId), describe($0.peer), opt($0.subscribers), opt($0.sponsorInfo), opt($0.additionalInfo)] as [Any] }
        }
    case "adEquality":
        let user = EnginePeer(host.fixtureUser(1))
        let other = EnginePeer(host.fixtureUser(2))
        let base = AdPeer(opaqueId: Data([1]), peer: user, subscribers: 1, sponsorInfo: "a", additionalInfo: "b")
        return [
            base == AdPeer(opaqueId: Data([1]), peer: user, subscribers: 1, sponsorInfo: "a", additionalInfo: "b"),
            base == AdPeer(opaqueId: Data([2]), peer: user, subscribers: 1, sponsorInfo: "a", additionalInfo: "b"),
            base == AdPeer(opaqueId: Data([1]), peer: other, subscribers: 1, sponsorInfo: "a", additionalInfo: "b"),
            base == AdPeer(opaqueId: Data([1]), peer: user, subscribers: 2, sponsorInfo: "a", additionalInfo: "b"),
            base == AdPeer(opaqueId: Data([1]), peer: user, subscribers: 1, sponsorInfo: nil, additionalInfo: "b"),
            base == AdPeer(opaqueId: Data([1]), peer: user, subscribers: 1, sponsorInfo: "a", additionalInfo: nil),
            FoundPeer(peer: user, subscribers: 1) == FoundPeer(peer: user, subscribers: 1),
            FoundPeer(peer: user, subscribers: 1) == FoundPeer(peer: user, subscribers: nil),
        ]
    case "importToken":
        return outcome(peers.importContactToken(token: a[1] as! String)) { describe($0) }
    case "exportToken":
        return outcome(peers.exportContactToken()) { opt($0.map { [$0.url, $0.expires] as [Any] }) }
    case "exportFree":
        return outcome(peers.exportNoPaidMessagesToken(revoke: a[1] as! Bool, temporary: a[2] as! Bool)) { opt($0.map { [$0.token, $0.url, opt($0.expires)] as [Any] }) }
    case "importFree":
        return outcome(peers.importNoPaidMessagesToken(peerId: peerId(a[1]), token: a[2] as! String)) { describe($0) }
    case "price":
        let id = peerId(a[1])
        return try write { $0.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in CachedUserData().withUpdatedSendPaidMessageStars((a[2] as? Int64).map { StarsAmount(value: $0, nanos: 0) }) }) }
    case "readPrice":
        let id = peerId(a[1])
        return try read { opt(($0.getPeerCachedData(peerId: id) as? CachedUserData)?.sendPaidMessageStars?.value) }
    case "ensure":
        let peer = EnginePeer(try makePeer(a[1] as! Fields))
        return outcome(peers.ensurePeerIsLocallyAvailable(peer: peer)) { describe($0) }
    case "ensureAll":
        let values = try (a[1] as! [Fields]).map { EnginePeer(try makePeer($0)) }
        return outcome(peers.ensurePeersAreLocallyAvailable(peers: values)) { _ in "value" }
    case "chatList":
        let entries = a[1] as! [[Any]]
        return try write { transaction in
            for entry in entries {
                let id = peerId(entry[0])
                transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: entry[1] as! Int32), pinningIndex: nil, minTimestamp: entry[2] as? Int32))
            }
        }
    case "recentSecret":
        return outcome(peers.mostRecentSecretChat(id: peerId(a[1]))) { opt($0.map(key)) }
    case "chatListPeers":
        let muted = a[1] as! Bool
        let predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil,
            includeAdditionalPeerGroupIds: [], include: { peer, _, _, _, _ in muted || peer.id.namespace == Namespaces.Peer.CloudUser })
        return outcome(peers.getChatListPeers(filterPredicate: predicate)) { $0.map { key($0.id) }.sorted { $0.lexicographicallyPrecedes($1) } }
    case "tokens":
        let tokens = peers.tokenizeSearchString(string: a[1] as! String, transliteration: .none)
        let other = peers.tokenizeSearchString(string: a[2] as! String, transliteration: (a[3] as! Bool) ? .transliterated : .combined)
        return [tokens.map { Array($0.getData(0, length: $0.length)) }, other.map { Array($0.getData(0, length: $0.length)) }, peers.matchSearchTokens(tokens, with: other)] as [Any]
    case "channelCache":
        let id = peerId(a[1])
        return try write { $0.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in CachedChannelData() }) }
    case "readChannelCache":
        let id = peerId(a[1])
        return try read { transaction in
            guard let data = transaction.getPeerCachedData(peerId: id) as? CachedChannelData else { return NSNull() }
            var hidden: Any = NSNull()
            if case let .known(value) = data.membersHidden { hidden = value.value as Any }
            var asMessages: Any = NSNull()
            if case let .known(value) = data.viewForumAsMessages { asMessages = value }
            return [hidden, asMessages]
        }
    case "membersHidden":
        return outcome(peers.updateChannelMembersHidden(peerId: peerId(a[1]), value: a[2] as! Bool)) { _ in "value" }
    case "viewAsMessages":
        return outcome(peers.updateForumViewAsMessages(peerId: peerId(a[1]), value: a[2] as! Bool)) { _ in "value" }
    case "messageLink":
        return outcome(peers.resolveMessageLink(slug: a[1] as! String)) { value in
            opt(value.map { [describe($0.peer), $0.message, $0.entities.map { [$0.range.lowerBound, $0.range.upperBound] }] as [Any] })
        }
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEnginePeerLookup(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let api = TelegramEngine(account: account)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        for a in input["actions"] as! [[Any]] {
            trace.append(try apply(a, account: account, engine: api, host: host))
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
