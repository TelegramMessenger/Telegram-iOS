#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func rosterId(_ value: Any) -> PeerId {
    return PeerId((value as! NSNumber).int64Value)
}

private func rosterInt(_ value: Any?) -> Int32? {
    return (value as? NSNumber)?.int32Value
}

private func rosterBool(_ value: Any?) -> Bool? {
    return (value as? NSNumber)?.boolValue
}

private func rosterPeer(_ spec: [String: Any]) throws -> Peer {
    let id = rosterId(spec["id"]!)
    let date = rosterInt(spec["date"]) ?? 0
    let status = spec["status"] as? String ?? "member"
    let community = (spec["community"] as? NSNumber).map { PeerId($0.int64Value) }
    switch spec["kind"] as! String {
    case "user":
        return TelegramUser(id: id, accessHash: .personal(5), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: rosterBool(spec["hidden"]),
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil,
            verificationIconFileId: nil)
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member,
            membership: status == "member" ? .Member : .Left, flags: status == "deactivated" ? [.deactivated] : [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: date, version: 1)
    case "channel":
        let participation: TelegramChannelParticipationStatus = status == "member" ? .member : (status == "left" ? .left : .kicked)
        return TelegramChannel(id: id, accessHash: .personal(5), title: "Channel", username: nil, photo: [], creationDate: date,
            version: 1, participationStatus: participation, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil,
            adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: rosterBool(spec["hidden"]),
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: community)
    case "community":
        let participation: TelegramCommunityParticipationStatus = status == "member" ? .member : (status == "left" ? .left : .kicked)
        return TelegramCommunity(id: id, accessHash: .personal(5), title: spec["title"] as? String ?? "Community", photo: [],
            creationDate: date, participationStatus: participation, flags: TelegramCommunityFlags(),
            collapsedInDialogs: rosterBool(spec["collapsed"]), adminRights: nil, defaultBannedRights: nil)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func rosterInclusion(_ value: PeerChatListInclusion) -> Any {
    switch value {
    case .notIncluded:
        return NSNull()
    case let .ifHasMessagesOrOneOf(groupId, pinningIndex, minTimestamp):
        return [groupId.rawValue, pinningIndex.map { Int($0) as Any } ?? NSNull(), minTimestamp.map { $0 as Any } ?? NSNull()] as [Any]
    }
}

private func rosterPresence(_ value: PeerPresence?) -> Any {
    guard let value = value as? TelegramUserPresence else {
        return NSNull()
    }
    let status: [Any]
    switch value.status {
    case .none: status = ["none"]
    case let .present(until): status = ["present", until]
    case let .recently(isHidden): status = ["recently", isHidden]
    case let .lastWeek(isHidden): status = ["lastWeek", isHidden]
    case let .lastMonth(isHidden): status = ["lastMonth", isHidden]
    }
    return [status, value.lastActivity] as [Any]
}

private func rosterSnapshot(_ transaction: Transaction, ids: [PeerId], fields: [String]) -> [String: Any] {
    var result: [String: Any] = [:]
    for field in fields {
        switch field {
        case "inclusion":
            result[field] = ids.map { rosterInclusion(transaction.getPeerChatListInclusion($0)) }
        case "stories":
            result[field] = ids.map { id -> Any in
                guard let stats = transaction.getPeerStoryStats(peerId: id) else {
                    return NSNull()
                }
                return [stats.totalCount, stats.unseenCount, stats.hasLiveItems] as [Any]
            }
        case "presence":
            result[field] = ids.map { rosterPresence(transaction.getPeerPresence(peerId: $0)) }
        case "filtered":
            result[field] = transaction.getAllStorySubscriptions(key: .filtered).peerIds.map { $0.toInt64() }
        case "hidden":
            result[field] = transaction.getAllStorySubscriptions(key: .hidden).peerIds.map { $0.toInt64() }
        case "contacts":
            result[field] = transaction.getContactPeerIds().map { $0.toInt64() }.sorted()
        case "titles":
            result[field] = ids.map { id -> Any in
                if let community = transaction.getPeer(id) as? TelegramCommunity {
                    return community.title
                }
                return NSNull()
            }
        default:
            break
        }
    }
    return result
}

private func rosterParse<T>(_ value: Any) -> T {
    return Api.parse(Buffer(data: Data((value as! [NSNumber]).map { $0.uint8Value }))) as! T
}

func observeLinkedStateUpdatePeers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let ids = (input["ids"] as! [NSNumber]).map { PeerId($0.int64Value) }
    let fields = input["fields"] as! [String]
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let accountPeerId = account.peerId
        for step in input["steps"] as! [[Any]] {
            let answer: Any = try host.first(account.postbox.transaction { transaction -> Result<Any, Error> in
                return Result {
                    var answer: Any = NSNull()
                    switch step[0] as! String {
                    case "store":
                        let peers = try (step[1] as! [[String: Any]]).map(rosterPeer)
                        updatePeersCustom(transaction: transaction, peers: peers, update: { _, new in new })
                    case "exclude":
                        answer = (step[1] as! [NSNumber]).map { number -> Bool in
                            let id = PeerId(number.int64Value)
                            return shouldExcludePeerFromChatList(transaction: transaction, peerId: id)
                        }
                    case "setInclusion":
                        let value = step[2] as! [Any]
                        transaction.updatePeerChatListInclusion(rosterId(step[1]), inclusion: .ifHasMessagesOrOneOf(
                            groupId: PeerGroupId(rawValue: rosterInt(value[0])!),
                            pinningIndex: rosterInt(value[1]).map { UInt16($0) }, minTimestamp: rosterInt(value[2])))
                    case "include":
                        updatePeerChatInclusionWithMinTimestamp(transaction: transaction, id: rosterId(step[1]),
                            minTimestamp: rosterInt(step[2])!, forceRootGroupIfNotExists: rosterBool(step[3])!)
                    case "community":
                        updateCommunityChatListInclusion(transaction: transaction, communityId: rosterId(step[1]),
                            collapsedInDialogs: rosterBool(step[2])!, minTimestamp: rosterInt(step[3]))
                    case "subscriptions":
                        transaction.replaceAllStorySubscriptions(key: step[1] as! String == "hidden" ? .hidden : .filtered, state: nil,
                            peerIds: (step[2] as! [NSNumber]).map { PeerId($0.int64Value) })
                    case "setContacts":
                        transaction.replaceContactPeerIds(Set((step[1] as! [NSNumber]).map { PeerId($0.int64Value) }))
                    case "isContact":
                        let user = try rosterPeer(step[1] as! [String: Any]) as! TelegramUser
                        _internal_updatePeerIsContact(transaction: transaction, user: user, isContact: rosterBool(step[2])!)
                    case "api":
                        let chats: [Api.Chat] = (step[1] as! [Any]).map(rosterParse)
                        let users: [Api.User] = (step[2] as! [Any]).map(rosterParse)
                        updatePeers(transaction: transaction, accountPeerId: accountPeerId,
                            peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
                    case "contacts":
                        updateContacts(transaction: transaction, apiUsers: (step[1] as! [Any]).map(rosterParse))
                    case "presences":
                        var presences: [PeerId: UpdatedApiPresence] = [:]
                        for entry in step[1] as! [[Any]] {
                            let id = entry[0] is NSNull ? accountPeerId : rosterId(entry[0])
                            let status: Api.UserStatus = rosterParse(entry[1])
                            presences[id] = UpdatedApiPresence(status: status, isMin: rosterBool(entry[2])!)
                        }
                        updatePeerPresencesClean(transaction: transaction, accountPeerId: accountPeerId, peerPresences: presences)
                    case "activities":
                        var activities: [PeerId: Int32] = [:]
                        for entry in step[1] as! [[Any]] {
                            activities[entry[0] is NSNull ? accountPeerId : rosterId(entry[0])] = rosterInt(entry[1])!
                        }
                        updatePeerPresenceLastActivities(transaction: transaction, accountPeerId: accountPeerId, activities: activities)
                    default:
                        throw CocoaError(.featureUnsupported)
                    }
                    return answer
                }
            }).get()
            var snapshot = try host.first(account.postbox.transaction { rosterSnapshot($0, ids: ids, fields: fields) })
            if fields.contains("readSync") {
                let view = try host.first(account.postbox.synchronizePeerReadStatesView())
                snapshot["readSync"] = view.operations.keys.map { $0.toInt64() }.filter { ids.contains(PeerId($0)) }.sorted()
            }
            if fields.contains("answer") {
                snapshot["answer"] = answer
            }
            trace.append(snapshot)
        }
    }
    return trace
}
#endif
