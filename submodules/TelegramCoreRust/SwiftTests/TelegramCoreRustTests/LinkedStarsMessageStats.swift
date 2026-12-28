#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func number(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func graph(_ spec: Any?) -> StatsGraph {
    let parts = spec as! [Any]
    switch parts[0] as! String {
    case "pending": return .OnDemand(token: parts[1] as! String)
    case "failed": return .Failed(error: parts[1] as! String)
    case "loaded": return .Loaded(token: parts[1] as? String, data: parts[2] as! String)
    default: return .Empty
    }
}

private func graphValue(_ value: StatsGraph) -> [Any] {
    switch value {
    case let .OnDemand(token): return ["pending", token]
    case let .Failed(error): return ["failed", error]
    case let .Loaded(token, data): return ["loaded", token.map { $0 as Any } ?? NSNull(), data]
    case .Empty: return ["empty"]
    }
}

private func messageStats(_ spec: Fields) -> MessageStats {
    MessageStats(views: spec["views"] as! Int, forwards: spec["forwards"] as! Int, reactions: spec["reactions"] as! Int,
        interactionsGraph: graph(spec["interactions"]), interactionsGraphDelta: number(spec["delta"]), reactionsGraph: graph(spec["emotions"]))
}

private func messageValue(_ value: MessageStats) -> [Any] {
    [value.views, value.forwards, value.reactions, graphValue(value.interactionsGraph), value.interactionsGraphDelta, graphValue(value.reactionsGraph)]
}

private func peer(_ spec: Fields) -> Peer {
    let id = PeerId(number(spec["peer"]))
    let hash = (spec["hash"] as? NSNumber).map { TelegramPeerAccessHash.personal($0.int64Value) }
    switch spec["kind"] as! String {
    case "channel":
        return TelegramChannel(id: id, accessHash: hash, title: "Channel", username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(1000), accessHash: 7, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        return TelegramUser(id: id, accessHash: hash, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

func observeLinkedStarsMessageStats(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: Fields = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let error = reply as? String {
                    return .error(error)
                }
                return .value(Data((reply as! [NSNumber]).map(\.uint8Value)))
            })
        }
        func barrier() throws {
            _ = try host.first(account.postbox.transaction { _ in true })
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.3))
        }
        func wait(_ condition: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 20)
            while !condition() && Date() < deadline {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
        }
        var messageContexts: [String: MessageStatsContext] = [:]
        var pollContexts: [String: PollStatsContext] = [:]
        for action in input["actions"] as! [Fields] {
            let name = action["name"] as? String ?? ""
            let messageId = { MessageId(peerId: PeerId(number(action["peer"])), namespace: Namespaces.Message.Cloud, id: Int32(number(action["id"]))) }
            switch action["op"] as! String {
            case "peer":
                let value = peer(action)
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [value], update: { _, updated in updated })
                    if let datacenter = action["dc"] as? NSNumber {
                        transaction.updatePeerCachedData(peerIds: [value.id], update: { _, _ in
                            CachedChannelData().withUpdatedStatsDatacenterId(datacenter.int32Value)
                        })
                    }
                })
            case "message":
                var attributes: [MessageAttribute] = []
                if let views = action["views"] as? Int {
                    attributes.append(ViewCountMessageAttribute(count: views))
                }
                if let forwards = action["forwards"] as? Int {
                    attributes.append(ForwardCountMessageAttribute(count: forwards))
                }
                if let reactions = action["reactions"] as? [Int] {
                    attributes.append(ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: reactions.enumerated().map { index, count in
                        MessageReaction(value: .builtin("r\(index)"), count: Int32(count), chosenOrder: nil)
                    }, recentPeers: [], topPeers: []))
                }
                let id = messageId()
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages([StoreMessage(id: .Id(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil,
                        text: "m", attributes: attributes, media: [])], location: .Random)
                })
            case "openMessage":
                messageContexts[name] = MessageStatsContext(account: account, messageId: messageId())
            case "openPoll":
                pollContexts[name] = PollStatsContext(account: account, messageId: messageId())
            case "messageState":
                let context = messageContexts[name]!
                if action["empty"] != nil {
                    try barrier()
                    let value = try host.first(context.state)
                    trace.append(value.stats.map { messageValue($0) as Any } ?? NSNull())
                } else {
                    let value = try host.first(context.state |> filter { $0.stats != nil })
                    trace.append(messageValue(value.stats!))
                }
            case "pollState":
                let context = pollContexts[name]!
                if action["empty"] != nil {
                    try barrier()
                    let value = try host.first(context.state)
                    trace.append(value.stats.map { graphValue($0.votesGraph) as Any } ?? NSNull())
                } else {
                    let expected = action["graph"].map { graph($0) }
                    let value = try host.first(context.state |> filter { state in
                        guard let stats = state.stats else { return false }
                        return expected.map { $0 == stats.votesGraph } ?? true
                    })
                    trace.append(graphValue(value.stats!.votesGraph))
                }
            case "loadVotes":
                pollContexts[name]!.loadVotesGraph()
            case "detail":
                let source = graph(action["graph"])
                let x = number(action["x"])
                let signal = messageContexts[name].map { $0.loadDetailedGraph(source, x: x) } ?? pollContexts[name]!.loadDetailedGraph(source, x: x)
                let results = Atomic<[Any]>(value: [])
                let completed = Atomic<Bool>(value: false)
                let disposable = signal.start(next: { value in
                    _ = results.modify { $0 + [value.map { graphValue($0) as Any } ?? NSNull()] }
                }, completed: {
                    _ = completed.swap(true)
                })
                if action["pending"] != nil {
                    try barrier()
                } else {
                    wait { completed.with { $0 } }
                }
                disposable.dispose()
                trace.append([results.with { $0 }, completed.with { $0 }] as [Any])
            case "barrier":
                try barrier()
            case "waitRequests":
                let method = action["method"] as! String
                let count = Int(number(action["count"]))
                wait { engine.payloads(method).count >= count }
                try barrier()
            case "compareMessage":
                let base = action["base"] as! Fields
                trace.append((action["others"] as! [Fields]).map { change in
                    messageStats(base) == messageStats(base.merging(change, uniquingKeysWith: { $1 }))
                })
                trace.append(messageValue(messageStats(base).withUpdatedInteractionsGraph(graph(action["replacement"]))))
            case "comparePoll":
                let base = PollStats(votesGraph: graph(action["base"]))
                trace.append((action["others"] as! [Any]).map { base == PollStats(votesGraph: graph($0)) })
                trace.append(graphValue(base.withUpdatedVotesGraph(graph(action["replacement"])).votesGraph))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            rpc[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
