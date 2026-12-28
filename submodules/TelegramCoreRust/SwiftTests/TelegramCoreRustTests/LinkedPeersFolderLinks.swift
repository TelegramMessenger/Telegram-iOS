#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func linkedLinksNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func linkedLinksId(_ value: Any) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: ._internalFromInt32Value(fields[0].int32Value), id: ._internalFromInt64Value(fields[1].int64Value))
}

private func linkedLinksRef(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func linkedLinksRefs(_ ids: [PeerId]) -> [[Int64]] {
    ids.map(linkedLinksRef).sorted { $0.lexicographicallyPrecedes($1) }
}

private func linkedLinksPeer(_ fields: [String: Any]) throws -> Peer {
    let id = linkedLinksId(fields["id"]!)
    let number = id.id._internalGetInt64Value()
    switch fields["kind"] as! String {
    case "user":
        return TelegramUser(id: id, accessHash: .personal(number + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: fields["premium"] as? Bool == true ? [.isPremium] : [], emojiStatus: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            subscriberCount: nil, verificationIconFileId: nil)
    case "kicked":
        return TelegramChannel(id: id, accessHash: .personal(number + 2000), title: "Channel", username: nil, photo: [],
            creationDate: 1, version: 1, participationStatus: .kicked, info: .broadcast(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedLinksContents(_ contents: ChatFolderLinkContents) -> [String: Any] {
    [
        "id": linkedLinksNull(contents.localFilterId),
        "title": linkedLinksNull(contents.title.map { [$0.text, $0.entities.count, $0.enableAnimations] as [Any] }),
        "peers": contents.peers.map { linkedLinksRef($0.id) }, "members": linkedLinksRefs(Array(contents.alreadyMemberPeerIds)),
        "counts": contents.memberCounts.sorted { $0.key.toInt64() < $1.key.toInt64() }.map { [linkedLinksRef($0.key), $0.value] as [Any] }
    ]
}

private func linkedLinksSharePeer(_ fields: [String: Any]) -> Peer {
    let flag = { (name: String) in fields[name] as? Bool == true }
    let rights = TelegramChatAdminRights(rights: flag("invite") ? .canInviteUsers : .canChangeInfo)
    let id = { (namespace: PeerId.Namespace) in PeerId(namespace: namespace, id: ._internalFromInt64Value(5)) }
    switch fields["kind"] as! String {
    case "group":
        let role: TelegramGroupRole
        switch fields["role"] as! String {
        case "creator": role = .creator(rank: nil)
        case "admin": role = .admin(rights, rank: nil)
        default: role = .member
        }
        return TelegramGroup(id: id(Namespaces.Peer.CloudGroup), title: "Group", photo: [], participantCount: 1, role: role, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "channel":
        return TelegramChannel(id: id(Namespaces.Peer.CloudChannel), accessHash: .personal(1), title: "Channel", username: fields["username"] as? String, photo: [],
            creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])),
            flags: TelegramChannelFlags(rawValue: (flag("creator") ? TelegramChannelFlags.isCreator.rawValue : 0) | (flag("requestToJoin") ? TelegramChannelFlags.requestToJoin.rawValue : 0)),
            restrictionInfo: nil, adminRights: flag("admin") ? rights : nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: flag("extraUsername") ? [TelegramPeerUsername(flags: .isActive, username: "extra")] : [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
    default:
        return TelegramUser(id: id(Namespaces.Peer.CloudUser), accessHash: nil, firstName: nil, lastName: nil, username: "user", phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

func observeLinkedPeersFolderLinks(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let peers = TelegramEngine(account: account).peers
        var remembered: [String: ChatFolderUpdates] = [:]
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func outcome<T, E>(_ signal: Signal<T, E>, _ encode: @escaping (T) -> Any) throws -> Any {
            let result = try host.first(signal
            |> map { value -> [Any]? in ["value", encode(value)] }
            |> `catch` { error -> Signal<[Any]?, NoError> in .single(["error", String(describing: error)]) }
            |> then(.single(nil))
            |> take(1))
            return linkedLinksNull(result)
        }
        func updates(_ folderId: Int32) throws -> ChatFolderUpdates? {
            try host.first(peers.subscribedChatFolderUpdates(folderId: folderId))
        }
        func install(_ values: [[String: Any]]) throws {
            let filters = values.map { fields -> ChatListFilter in
                let id = (fields["id"] as! NSNumber).int32Value
                if id == 0 {
                    return .allChats
                }
                let data = ChatListFilterData(isShared: fields["shared"] as! Bool, hasSharedLinks: false, categories: [], excludeMuted: false,
                    excludeRead: false, excludeArchived: false,
                    includePeers: ChatListFilterIncludePeers(peers: (fields["include"] as! [Any]).map(linkedLinksId), pinnedPeers: []),
                    excludePeers: [], color: nil)
                return .filter(id: id,
                    title: ChatFolderTitle(text: fields["title"] as! String, entities: [], enableAnimations: fields["animations"] as! Bool),
                    emoticon: nil, data: data)
            }
            _ = try host.first(peers.updateChatListFiltersInteractively { _ in filters })
        }
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "canShare":
                trace.append(canShareLinkToPeer(peer: EnginePeer(linkedLinksSharePeer(step[1] as! [String: Any]))))
            case "peers":
                let records = try (step[1] as! [[String: Any]]).map(linkedLinksPeer)
                _ = try transaction { tx in updatePeersCustom(transaction: tx, peers: records, update: { _, updated in updated }) }
            case "limits":
                let values = step[1] as! [String: NSNumber]
                _ = try transaction { tx in
                    let data = JSON.dictionary(values.mapValues { .number($0.doubleValue) })
                    tx.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: data, hash: 1)))
                }
            case "member":
                let id = linkedLinksId(step[1])
                _ = try transaction { $0.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 20)) }
            case "folders":
                try install(step[1] as! [[String: Any]])
            case "ageUpdates":
                _ = try transaction { tx in
                    let _ = updateChatListFiltersState(transaction: tx) { state in
                        var state = state
                        state.updates = state.updates.map { ChatListFiltersState.ChatListFilterUpdates(folderId: $0.folderId, timestamp: 0, peerIds: $0.peerIds, memberCounts: $0.memberCounts) }
                        return state
                    }
                }
            case "joinThenInstall":
                let result = Atomic<[Any]?>(value: nil)
                let subscription = peers.joinChatFolderLink(slug: step[1] as! String, peerIds: []).start(next: { value in
                    _ = result.swap(["value", [value.folderId, value.title.text, value.newChatCount] as [Any]])
                }, error: { error in
                    _ = result.swap(["error", String(describing: error)])
                })
                defer { subscription.dispose() }
                func wait(_ timeout: TimeInterval, _ condition: @escaping () -> Bool) -> Bool {
                    let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
                    return XCTWaiter.wait(for: [met], timeout: timeout) == .completed
                }
                let count = (step[3] as! NSNumber).intValue
                trace.append(wait(25) { engine.payloads("chatlists.joinChatlistInvite").count >= count })
                trace.append(wait(1) { result.with { $0 } != nil })
                try install(step[2] as! [[String: Any]])
                _ = wait(25) { result.with { $0 } != nil }
                trace.append(linkedLinksNull(result.with { $0 }))
            case "export":
                let ids = (step[3] as! [Any]).map(linkedLinksId)
                trace.append(try outcome(peers.exportChatFolder(filterId: (step[1] as! NSNumber).int32Value, title: step[2] as! String, peerIds: ids)) { $0.link })
            case "check":
                trace.append(try outcome(peers.checkChatFolderLink(slug: step[1] as! String), linkedLinksContents))
            case "join":
                let ids = (step[2] as! [Any]).map(linkedLinksId)
                trace.append(try outcome(peers.joinChatFolderLink(slug: step[1] as! String, peerIds: ids)) { value in
                    [value.folderId, value.title.text, value.title.entities.count, value.title.enableAnimations, value.newChatCount] as [Any]
                })
            case "poll":
                trace.append(try outcome(_internal_pollChatFolderUpdatesOnce(account: account, folderId: (step[1] as! NSNumber).int32Value)) { _ in NSNull() })
            case "updates":
                let value = try updates((step[1] as! NSNumber).int32Value)
                trace.append(linkedLinksNull(value.map { [$0.folderId, $0.availableChatsToJoin, linkedLinksContents($0.chatFolderLinkContents)] as [Any] }))
            case "remember":
                remembered[step[2] as! String] = try updates((step[1] as! NSNumber).int32Value)
            case "same":
                trace.append(remembered[step[1] as! String]! == remembered[step[2] as! String]!)
            case "joinAvailable":
                let ids = (step[2] as! [Any]).map(linkedLinksId)
                let pending = remembered[step[1] as! String]!
                trace.append(try outcome(peers.joinAvailableChatsInFolder(updates: pending, peerIds: ids)) { _ in NSNull() })
            case "stored":
                trace.append(try transaction { tx in
                    _internal_currentChatListFiltersState(transaction: tx).updates.map { update in
                        [update.folderId, update.peerIds.map(linkedLinksRef), update.memberCounts.map { [linkedLinksRef($0.id), $0.count] as [Any] }] as [Any]
                    }
                })
            case "hide":
                trace.append(try outcome(peers.hideChatFolderUpdates(folderId: (step[1] as! NSNumber).int32Value)) { _ in NSNull() })
            case "suggestions":
                trace.append(try host.first(peers.requestLeaveChatFolderSuggestions(folderId: (step[1] as! NSNumber).int32Value)).map(linkedLinksRef))
            case "leave":
                let ids = (step[2] as! [Any]).map(linkedLinksId)
                trace.append(try outcome(peers.leaveChatFolder(folderId: (step[1] as! NSNumber).int32Value, removePeerIds: ids)) { _ in NSNull() })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
