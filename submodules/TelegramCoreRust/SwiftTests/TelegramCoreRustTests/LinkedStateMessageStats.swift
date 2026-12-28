#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func messageStatsGraph(_ value: StatsGraph) -> [Any] {
    switch value {
    case let .OnDemand(token): return ["pending", token]
    case let .Failed(error): return ["failed", error]
    case let .Loaded(token, data): return ["loaded", token.map { $0 as Any } ?? NSNull(), data]
    case .Empty: return ["empty"]
    }
}

private func messageStatsRow(_ stats: MessageStats?) -> Any {
    guard let stats else { return NSNull() }
    return [stats.views, stats.forwards, stats.reactions, messageStatsGraph(stats.interactionsGraph), stats.interactionsGraphDelta,
        messageStatsGraph(stats.reactionsGraph)] as [Any]
}

private func messageStatsGraphInput(_ fields: [String]) -> StatsGraph {
    switch fields[0] {
    case "pending": return .OnDemand(token: fields[1])
    case "loaded": return .Loaded(token: fields[1], data: fields[2])
    case "failed": return .Failed(error: fields[1])
    default: return .Empty
    }
}

private func messageStatsSeed(_ input: [String: Any], account: Account, host: OfflineAccountCase) throws {
    for row in input["peers"] as! [[String: Any]] {
        let id = PeerId((row["id"] as! NSNumber).int64Value)
        let channel = TelegramChannel(id: id, accessHash: (row["hash"] as? NSNumber).map { .personal($0.int64Value) }, title: "Stats",
            username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])),
            flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil)
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, new in new })
            if let datacenter = row["dc"] as? NSNumber {
                transaction.updatePeerCachedData(peerIds: [id]) { _, _ in CachedChannelData().withUpdatedStatsDatacenterId(datacenter.int32Value) }
            }
        })
    }
    for row in input["messages"] as! [[String: Any]] {
        var attributes: [MessageAttribute] = []
        if let views = row["views"] as? NSNumber { attributes.append(ViewCountMessageAttribute(count: views.intValue)) }
        if let forwards = row["forwards"] as? NSNumber { attributes.append(ForwardCountMessageAttribute(count: forwards.intValue)) }
        if let reactions = row["reactions"] as? [NSNumber] {
            attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions.enumerated().map { index, count in
                MessageReaction(value: .custom(Int64(index + 1)), count: count.int32Value, chosenOrder: nil)
            }, recentPeers: [], topPeers: []))
        }
        let message = StoreMessage(id: MessageId(peerId: PeerId((row["peer"] as! NSNumber).int64Value), namespace: Namespaces.Message.Cloud,
            id: (row["id"] as! NSNumber).int32Value), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
            timestamp: 1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "post",
            attributes: attributes, media: [])
        _ = try host.first(account.postbox.transaction { transaction in
            _ = transaction.addMessages([message], location: .Random)
        })
    }
}

func observeLinkedStateMessageStats(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        try messageStatsSeed(input, account: account, host: host)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let error = reply as? String { return .error(error) }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        var messageContext: MessageStatsContext?
        var pollContext: PollStatsContext?
        var lastMessage: MessageStats?
        var lastPoll: PollStats?
        var trace: [Any] = []
        for action in input["actions"] as! [[String: Any]] {
            func messageId() -> MessageId {
                MessageId(peerId: PeerId((action["peer"] as! NSNumber).int64Value), namespace: Namespaces.Message.Cloud,
                    id: (action["id"] as! NSNumber).int32Value)
            }
            switch action["op"] as! String {
            case "message":
                messageContext = MessageStatsContext(account: account, messageId: messageId())
                lastMessage = nil
                trace.append(messageStatsRow(try host.first(messageContext!.state).stats))
            case "nextMessage":
                let previous = lastMessage
                let state = try host.first(messageContext!.state |> filter { $0.stats != previous })
                lastMessage = state.stats
                trace.append(messageStatsRow(state.stats))
            case "settleMessage":
                _ = try host.first(account.postbox.transaction { _ in true })
                trace.append(messageStatsRow(try host.first(messageContext!.state).stats))
            case "messageDetail":
                let graph = messageStatsGraphInput(action["graph"] as! [String])
                let detail = try host.first(messageContext!.loadDetailedGraph(graph, x: (action["x"] as! NSNumber).int64Value))
                trace.append(detail.map { messageStatsGraph($0) as Any } ?? NSNull())
            case "poll":
                pollContext = PollStatsContext(account: account, messageId: messageId())
                lastPoll = nil
                pollContext!.loadVotesGraph()
                trace.append(try host.first(pollContext!.state).stats.map { messageStatsGraph($0.votesGraph) as Any } ?? NSNull())
            case "nextPoll":
                let previous = lastPoll
                let state = try host.first(pollContext!.state |> filter { $0.stats != previous })
                lastPoll = state.stats
                trace.append(state.stats.map { messageStatsGraph($0.votesGraph) as Any } ?? NSNull())
            case "settlePoll":
                _ = try host.first(account.postbox.transaction { _ in true })
                trace.append(try host.first(pollContext!.state).stats.map { messageStatsGraph($0.votesGraph) as Any } ?? NSNull())
            case "votes":
                pollContext!.loadVotesGraph()
                trace.append(NSNull())
            case "pollDetail":
                let graph = messageStatsGraphInput(action["graph"] as! [String])
                let detail = try host.first(pollContext!.loadDetailedGraph(graph, x: (action["x"] as! NSNumber).int64Value))
                trace.append(detail.map { messageStatsGraph($0) as Any } ?? NSNull())
            case "equality":
                let graph = StatsGraph.Empty
                let other = StatsGraph.Failed(error: "x")
                let base = MessageStats(views: 1, forwards: 2, reactions: 3, interactionsGraph: graph, interactionsGraphDelta: 4, reactionsGraph: graph)
                let variants = [
                    base,
                    MessageStats(views: 9, forwards: 2, reactions: 3, interactionsGraph: graph, interactionsGraphDelta: 4, reactionsGraph: graph),
                    MessageStats(views: 1, forwards: 9, reactions: 3, interactionsGraph: graph, interactionsGraphDelta: 4, reactionsGraph: graph),
                    MessageStats(views: 1, forwards: 2, reactions: 9, interactionsGraph: graph, interactionsGraphDelta: 4, reactionsGraph: graph),
                    base.withUpdatedInteractionsGraph(other),
                    MessageStats(views: 1, forwards: 2, reactions: 3, interactionsGraph: graph, interactionsGraphDelta: 9, reactionsGraph: graph),
                    MessageStats(views: 1, forwards: 2, reactions: 3, interactionsGraph: graph, interactionsGraphDelta: 4, reactionsGraph: other)
                ]
                let poll = PollStats(votesGraph: graph)
                trace.append([variants.map { $0 == base }, [poll == poll, poll == poll.withUpdatedVotesGraph(other)],
                    messageStatsRow(variants[4])] as [Any])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["payloads"] = Dictionary(uniqueKeysWithValues: (input["methods"] as! [String]).map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
        messageContext = nil
        pollContext = nil
    }
    return result
}
#endif
