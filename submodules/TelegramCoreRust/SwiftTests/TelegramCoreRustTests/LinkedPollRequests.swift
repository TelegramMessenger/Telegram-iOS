#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PollRequestFields = [String: Any]

private func requestEntities(_ fields: PollRequestFields) throws -> [MessageTextEntity] {
    try JSONDecoder().decode([MessageTextEntity].self, from: JSONSerialization.data(withJSONObject: fields["entities"]!))
}

private func requestAttachment(_ fields: PollRequestFields) throws -> Media {
    func id() -> MediaId { MediaId(namespace: fields["ns"] as! Int32, id: fields["id"] as! Int64) }
    let reference = (fields["reference"] as? [UInt8]).map { Data($0) }
    switch fields["type"] as! String {
    case "photo":
        return TelegramMediaImage(imageId: id(), representations: [], immediateThumbnailData: nil, reference: .cloud(imageId: fields["cloud"] as! Int64, accessHash: fields["hash"] as! Int64, fileReference: reference), partialReference: nil, flags: [])
    case "file":
        let size = fields["size"] as! Int64
        let resource = CloudDocumentMediaResource(datacenterId: fields["dc"] as! Int, fileId: fields["cloud"] as! Int64, accessHash: fields["hash"] as! Int64, size: size, fileReference: reference, fileName: fields["name"] as? String)
        return TelegramMediaFile(fileId: id(), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: fields["mime"] as! String, size: size, attributes: [], alternativeRepresentations: [])
    case "map":
        let venue = (fields["venue"] as? PollRequestFields).map {
            MapVenue(title: $0["title"] as! String, address: $0["address"] as? String, provider: $0["provider"] as? String, id: $0["id"] as? String, type: $0["type"] as? String)
        }
        return TelegramMediaMap(latitude: fields["lat"] as! Double, longitude: fields["lon"] as! Double, heading: nil, accuracyRadius: fields["radius"] as? Double, venue: venue)
    case "page":
        return TelegramMediaWebpage(webpageId: id(), content: .Pending(fields["date"] as! Int32, fields["url"] as? String))
    default: throw CocoaError(.coderInvalidValue)
    }
}

private func requestPoll(_ f: PollRequestFields) throws -> TelegramMediaPoll {
    let options = try (f["options"] as! [PollRequestFields]).map {
        TelegramMediaPollOption(text: $0["text"] as! String, entities: try requestEntities($0), opaqueIdentifier: Data($0["option"] as! [UInt8]), date: $0["date"] as? Int32, addedBy: ($0["author"] as? Int64).map(PeerId.init))
    }
    let voters = (f["voters"] as? [PollRequestFields])?.map {
        TelegramMediaPollOptionVoters(selected: $0["selected"] as! Bool, opaqueIdentifier: Data($0["option"] as! [UInt8]), count: $0["count"] as? Int32, isCorrect: $0["correct"] as! Bool)
    }
    let solution = try (f["solution"] as? PollRequestFields).map {
        TelegramMediaPollResults.Solution(text: $0["text"] as! String, entities: try requestEntities($0))
    }
    let results = TelegramMediaPollResults(voters: voters, totalVoters: f["total"] as? Int32, recentVoters: (f["recent"] as! [Int64]).map(PeerId.init), solution: solution, hasUnseenVotes: f["unseen"] as? Bool, canViewStats: f["stats"] as! Bool)
    let multiple = f["multiple"] as! Bool
    let policy = f["policy"] as! [Bool]
    return TelegramMediaPoll(pollId: MediaId(namespace: f["ns"] as! Int32, id: f["id"] as! Int64),
        publicity: TelegramMediaPollPublicity(rawValue: f["publicity"] as! Int32)!,
        kind: (f["quiz"] as! Bool) ? .quiz(multipleAnswers: multiple) : .poll(multipleAnswers: multiple),
        text: f["text"] as! String, textEntities: try requestEntities(f), options: options,
        correctAnswers: (f["answers"] as? [[UInt8]])?.map { Data($0) }, results: results, isClosed: f["closed"] as! Bool,
        deadlineTimeout: f["timeout"] as? Int32, deadlineDate: f["deadline"] as? Int32, pollHash: f["hash"] as! Int64,
        openAnswers: policy[0], revotingDisabled: policy[1], shuffleAnswers: policy[2], hideResultsUntilClose: policy[3],
        attachedMedia: try (f["media"] as? PollRequestFields).map(requestAttachment), restrictToSubscribers: policy[4], countries: f["countries"] as! [String])
}

private func requestSnapshot(_ poll: TelegramMediaPoll) throws -> [Any] {
    func entities(_ items: [MessageTextEntity]) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(items))
    }
    let kind: String
    switch poll.kind {
    case .poll: kind = "poll"
    case .quiz: kind = "quiz"
    }
    let options = try poll.options.map { item -> [Any] in
        [item.text, try entities(item.entities), Array(item.opaqueIdentifier), item.date as Any, item.addedBy?.toInt64() as Any]
    }
    let results = poll.results
    let voters = results.voters?.map { item -> [Any] in
        [Array(item.opaqueIdentifier), item.selected, item.isCorrect, item.count as Any, item.recentVoters.map { $0.toInt64() }]
    }
    let solution = try results.solution.map { item -> [Any] in [item.text, try entities(item.entities)] }
    let coordinates = (poll.attachedMedia as? TelegramMediaMap).map { [$0.latitude, $0.longitude] }
    return [poll.pollId.namespace, poll.pollId.id, poll.publicity.rawValue, kind, poll.kind.multipleAnswers,
        poll.text, try entities(poll.textEntities), options, poll.correctAnswers?.map { Array($0) } as Any,
        poll.isClosed, poll.deadlineTimeout as Any, poll.deadlineDate as Any, poll.pollHash,
        [poll.openAnswers, poll.revotingDisabled, poll.shuffleAnswers, poll.hideResultsUntilClose, poll.restrictToSubscribers],
        poll.countries, coordinates as Any, voters as Any, results.totalVoters as Any, results.recentVoters.map { $0.toInt64() },
        solution as Any, results.hasUnseenVotes as Any, results.canViewStats]
}

func observeLinkedPollRequests(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(input["users"] as! [Int64], in: account)
        if let local = input["local"] as? Int64 {
            let peer = TelegramUser(id: PeerId(local), accessHash: nil, firstName: nil, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            _ = try host.first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [peer], update: { _, value in value })
            })
        }
        let replies = input["replies"] as! [String: [Any]]
        let gate = DispatchGroup()
        let held = input["hold"] as! Bool
        if held { gate.enter() }
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                let data = Data(value as! [UInt8])
                return held ? .after(gate, delay: .nanoseconds(0), data) : .value(data)
            })
        }
        var context: PollResultsContext?
        for action in input["actions"] as! [PollRequestFields] {
            func message(_ id: Int32? = nil) -> MessageId {
                MessageId(peerId: PeerId(action["peer"] as! Int64), namespace: input["namespace"] as! Int32, id: id ?? (action["id"] as! Int32))
            }
            func option() -> Data { Data(action["option"] as! [UInt8]) }
            switch action["op"] as! String {
            case "seed":
                let media: [Media] = try (action["poll"] as? PollRequestFields).map { [try requestPoll($0)] } ?? []
                let rows = (action["ids"] as! [Int32]).map { number -> StoreMessage in
                    let id = message(number)
                    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: action["date"] as! Int32, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: action["text"] as! String, attributes: [], media: media)
                }
                _ = try host.first(account.postbox.transaction { $0.addMessages(rows, location: .Random) })
            case "stored":
                let stored = try host.first(account.postbox.transaction { $0.getMessage(message())?.media.first as? TelegramMediaPoll })
                trace.append(try stored.map(requestSnapshot) as Any)
            case "vote":
                let ids = (action["options"] as! [[UInt8]]).map { Data($0) }
                let signal = _internal_requestMessageSelectPollOption(account: account, messageId: message(), opaqueIdentifiers: ids)
                    |> map { (nil as String?, $0) }
                    |> `catch` { error -> Signal<(String?, TelegramMediaPoll?), NoError> in .single((String(describing: error), nil)) }
                let (error, value) = try host.first(signal)
                trace.append([error as Any, try value.map(requestSnapshot) as Any] as [Any])
            case "add":
                let attachment = try (action["media"] as? PollRequestFields).map(requestAttachment)
                trace.append(try host.terminal(_internal_addPollOption(account: account, messageId: message(), text: action["text"] as! String, entities: try requestEntities(action), mediaReference: attachment.map { .standalone(media: $0) })))
            case "delete":
                trace.append(try host.terminal(_internal_deletePollOption(account: account, messageId: message(), opaqueIdentifier: option())))
            case "close":
                trace.append(try host.terminal(_internal_requestClosePoll(postbox: account.postbox, network: account.network, stateManager: account.stateManager, messageId: message())))
            case "open":
                context = PollResultsContext(account: account, messageId: message(), poll: try requestPoll(action["poll"] as! PollRequestFields))
            case "more":
                context!.loadMore(optionOpaqueIdentifier: option())
            case "release":
                gate.leave()
            case "state":
                let key = option()
                let loading = action["loading"] as! Bool
                let canLoadMore = action["canLoadMore"] as? Bool
                let state = try host.first(context!.state |> map { $0.options[key] } |> filter { value in
                    value?.isLoadingMore == loading && (canLoadMore == nil || value?.canLoadMore == canLoadMore)
                })!
                trace.append([state.peers.map { [$0.peer.peerId.toInt64(), Int64($0.date)] }, state.isLoadingMore, state.hasLoadedOnce, state.canLoadMore, state.count as Any] as [Any])
            case "cache", "seedCache":
                let pollId = MediaId(namespace: action["ns"] as! Int32, id: action["id"] as! Int64)
                let key = CachedPollOptionResult.key(pollId: pollId, optionOpaqueIdentifier: option())
                let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPollResults, key: key)
                if let peers = action["peers"] as? [Int64] {
                    let item = CachedPollOptionResult(peerIds: peers.map(PeerId.init), dates: action["dates"] as! [Int32], count: action["count"] as! Int32)
                    _ = try host.first(account.postbox.transaction { $0.putItemCacheEntry(id: id, entry: CodableEntry(item)!) })
                } else {
                    let item = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: id)?.get(CachedPollOptionResult.self) })
                    trace.append([key.getInt32(0), key.getInt64(4), Array(key.getData(12, length: option().count)), item?.peerIds.map { $0.toInt64() } as Any, item?.dates as Any, item?.count as Any] as [Any])
                }
            case "name":
                trace.append(try host.first(account.postbox.transaction { ($0.getPeer(PeerId(action["peer"] as! Int64)) as? TelegramUser)?.firstName }) as Any)
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
