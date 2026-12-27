#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias SearchFields = [String: Any]

private func searchPeerId(_ fields: [Int64]) -> PeerId {
    PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func searchObservedId(_ id: MessageId) -> [Any] {
    [id.peerId.namespace._internalGetInt32Value(), id.peerId.id._internalGetInt64Value(), id.namespace, id.id]
}

private func searchReference(_ fields: [Int64]) throws -> PeerReference {
    switch fields[0] {
    case 0: return .user(id: fields[1], accessHash: fields[2])
    case 1: return .group(id: fields[1])
    case 2: return .channel(id: fields[1], accessHash: fields[2])
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedSearchLocation(_ a: SearchFields) throws -> SearchMessagesLocation {
    let tags: MessageTags?
    switch a["tag"] as? String {
    case "photo": tags = .photo
    case "file": tags = .file
    case "video": tags = .video
    case "voice": tags = .voiceOrInstantVideo
    case nil: tags = nil
    default: throw CocoaError(.featureUnsupported)
    }
    let min = a["min"] as? Int32
    let max = a["max"] as? Int32
    let scope: TelegramSearchPeersScope
    switch a["scope"] as! String {
    case "peer":
        return .peer(peerId: searchPeerId(a["peer"] as! [Int64]), fromId: (a["from"] as? [Int64]).map(searchPeerId),
            tags: tags, reactions: (a["reactions"] as? [String])?.map { .builtin($0) }, threadId: a["thread"] as? Int64, minDate: min, maxDate: max)
    case "sent": return .sentMedia(tags: tags)
    case "everywhere": scope = .everywhere
    case "channels": scope = .channels
    case "groups": scope = .groups
    case "private": scope = .privateChats
    case "bots": scope = .bots
    case "posts": scope = .globalPosts(allowPaidStars: a["stars"] as? Int)
    default: throw CocoaError(.featureUnsupported)
    }
    return .general(scope: scope, groupId: (a["group"] as? Int32).map(PeerGroupId.group), tags: tags, minDate: min, maxDate: max,
        folderId: a["folder"] as? Int32, communityId: (a["community"] as? [Int64]).map(searchPeerId))
}

private func linkedSearchReply(_ value: Any) -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    return .value(Data(value as! [UInt8]))
}

func observeLinkedMessageSearch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map(linkedSearchReply))
        }
        for (method, routes) in input["routes"] as! [String: [[Any]]] {
            let responses = Dictionary(uniqueKeysWithValues: routes.map { (Data($0[0] as! [UInt8]), linkedSearchReply($0[1])) })
            let fallback = linkedSearchReply(input["fallback"]!)
            engine.route(method) { responses[$0] ?? fallback }
        }
        var pages: [(SearchMessagesResult, SearchMessagesState)] = []
        for a in input["actions"] as! [SearchFields] {
            let op = a["op"] as! String
            switch op {
            case "users": try host.seedUsers(a["ids"] as! [Int64], in: account)
            case "channel":
                let channel = TelegramChannel(id: searchPeerId(a["peer"] as! [Int64]), accessHash: .personal(a["hash"] as! Int64),
                    title: a["title"] as! String, username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member,
                    info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
                    defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                    profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                    subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
                _ = try host.terminal(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [channel], update: { _, new in new })
                    if let old = a["group"] as? [Int64] {
                        let group = TelegramGroup(id: searchPeerId(old), title: a["oldTitle"] as! String, photo: [], participantCount: 6,
                            role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
                        updatePeersCustom(transaction: tx, peers: [group], update: { _, new in new })
                        let id = MessageId(peerId: group.id, namespace: Namespaces.Message.Cloud, id: a["boundary"] as! Int32)
                        tx.updatePeerCachedData(peerIds: [channel.id]) { _, _ in
                            CachedChannelData().withUpdatedMigrationReference(ChannelMigrationReference(maxMessageId: id))
                        }
                    }
                })
            case "transcripts":
                let peer = searchPeerId(a["peer"] as! [Int64])
                let rows = (a["rows"] as! [SearchFields]).map { row -> StoreMessage in
                    let id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: row["id"] as! Int32)
                    let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: Int64(id.id)), partialReference: nil,
                        resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                        mimeType: a["mime"] as! String, size: a["size"] as? Int64,
                        attributes: [.Audio(isVoice: row["voice"] as! Bool, duration: a["duration"] as! Int, title: nil, performer: nil, waveform: nil)], alternativeRepresentations: [])
                    let transcript = AudioTranscriptionMessageAttribute(id: Int64(id.id), text: row["transcript"] as! String,
                        isPending: row["pending"] as! Bool, didRate: false, error: (row["failed"] as! Bool) ? .generic : nil)
                    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: row["thread"] as? Int64,
                        timestamp: row["date"] as! Int32, flags: [], tags: .voiceOrInstantVideo, globalTags: [], localTags: [], forwardInfo: nil,
                        authorId: searchPeerId(row["author"] as! [Int64]), text: row["body"] as! String, attributes: [transcript], media: [file])
                }
                _ = try host.terminal(account.postbox.transaction { $0.addMessages(rows, location: .UpperHistoryBlock) })
            case "scan":
                trace.append(try host.first(account.postbox.transaction { tx in
                    _internal_searchTranscribedVoiceMessages(transaction: tx, peerId: searchPeerId(a["peer"] as! [Int64]),
                        query: a["query"] as! String, threadId: a["thread"] as? Int64, fromId: (a["from"] as? [Int64]).map(searchPeerId),
                        minDate: a["min"] as? Int32, maxDate: a["max"] as? Int32).map { $0.id.id }
                }))
            case "count":
                trace.append(try host.first(_internal_getSearchMessageCount(account: account, location: try linkedSearchLocation(a), query: a["query"] as! String)) as Any)
            case "search", "hashtag":
                let previous = (a["page"] as? Int).map { pages[$0].1 }
                let query = a["query"] as! String
                let limit = a["limit"] as! Int32
                let page: (SearchMessagesResult, SearchMessagesState)
                if op == "hashtag" {
                    page = try host.first(_internal_searchHashtagPosts(account: account, hashtag: query, state: previous, limit: limit))
                } else {
                    page = try host.first(_internal_searchMessages(account: account, location: try linkedSearchLocation(a), query: query, state: previous, centerId: nil, limit: limit))
                }
                pages.append(page)
                let rows = page.0.messages.map { [searchObservedId($0.id), $0.timestamp, $0.text] as [Any] }
                trace.append([rows, page.0.totalCount, page.0.completed] as [Any])
            case "compare":
                let lhs = pages[a["left"] as! Int]
                let rhs = pages[a["right"] as! Int]
                trace.append([lhs.0 == rhs.0, lhs.1 == rhs.1])
            case "refresh": trace.append(try host.terminal(_internal_refreshGlobalPostSearchState(account: account)))
            case "budget":
                let value = try host.first(account.postbox.transaction { $0.getPreferencesEntry(key: PreferencesKeys.globalPostSearchState())?.get(TelegramGlobalPostSearchState.self) })
                trace.append(value.map { [$0.totalFreeSearches, $0.remainingFreeSearches, $0.price.value, $0.price.nanos, $0.unlockTimestamp as Any] as [Any] } as Any)
            case "lookup":
                let id = try host.first(_internal_searchMessageIdByTimestamp(account: account, peerId: searchPeerId(a["peer"] as! [Int64]), threadId: a["thread"] as? Int64, timestamp: a["date"] as! Int32))
                trace.append(id.map(searchObservedId) as Any)
            case "update":
                let peer = try searchReference(a["ref"] as! [Int64])
                trace.append(try host.terminal(_internal_updatedRemotePeer(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peer: peer)))
            case "names":
                let ids = (a["peers"] as! [[Int64]]).map(searchPeerId)
                trace.append(try host.first(account.postbox.transaction { tx in
                    ids.map { id -> String? in
                        let peer = tx.getPeer(id)
                        return (peer as? TelegramUser)?.firstName ?? (peer as? TelegramGroup)?.title ?? (peer as? TelegramChannel)?.title
                    }
                }))
            case "seed", "download", "fetch", "stored":
                let id = MessageId(peerId: searchPeerId(a["peer"] as! [Int64]), namespace: a["namespace"] as! Int32, id: a["id"] as! Int32)
                let message: Message?
                switch op {
                case "seed":
                    let row = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                        timestamp: a["date"] as! Int32, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                        authorId: id.peerId, text: a["text"] as! String, attributes: [], media: [])
                    _ = try host.terminal(account.postbox.transaction { $0.addMessages([row], location: .UpperHistoryBlock) })
                    continue
                case "stored": message = try host.first(account.postbox.transaction { $0.getMessage(id) })
                case "download": message = try host.first(_internal_downloadMessage(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, messageId: id))
                default:
                    let ref = try searchReference(a["ref"] as! [Int64])
                    let reference = MessageReference(content: .message(peer: ref, author: nil, id: id, timestamp: a["date"] as! Int32,
                        incoming: a["incoming"] as! Bool, secret: a["secret"] as! Bool, threadId: a["thread"] as? Int64))
                    message = try host.first(fetchRemoteMessage(accountPeerId: account.peerId, postbox: account.postbox, source: .network(account.network), message: reference))
                }
                trace.append(message.map { [searchObservedId($0.id), $0.timestamp, $0.text] as [Any] } as Any)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
