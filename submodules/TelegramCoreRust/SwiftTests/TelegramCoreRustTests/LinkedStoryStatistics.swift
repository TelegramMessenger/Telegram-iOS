#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func graph(_ graph: StatsGraph) -> Any {
    switch graph {
    case .Empty: return "empty"
    case let .Failed(error): return ["failed", error]
    case let .OnDemand(token): return ["onDemand", token]
    case let .Loaded(token, data): return ["loaded", optional(token), data] as [Any]
    }
}

private func makeGraph(_ value: Any) -> StatsGraph {
    let fields = value as! [Any]
    switch fields[0] as! String {
    case "failed": return .Failed(error: fields[1] as! String)
    case "onDemand": return .OnDemand(token: fields[1] as! String)
    case "loaded": return .Loaded(token: fields[1] as? String, data: fields[2] as! String)
    default: return .Empty
    }
}

private func storyStats(_ stats: StoryStats) -> Any {
    [graph(stats.interactionsGraph), stats.interactionsGraphDelta, graph(stats.reactionsGraph)] as [Any]
}

private func messageStats(_ stats: MessageStats) -> Any {
    [stats.views, stats.forwards, stats.reactions, graph(stats.interactionsGraph), stats.interactionsGraphDelta, graph(stats.reactionsGraph)] as [Any]
}

private func reaction(_ value: MessageReaction.Reaction?) -> Any {
    switch value {
    case let .builtin(text): return text
    case let .custom(id): return id
    case .stars: return "stars"
    case nil: return NSNull()
    }
}

private func media(_ value: EngineMedia) -> Any {
    if case let .contact(contact) = value {
        return [contact.firstName, contact.phoneNumber]
    }
    return "other"
}

private func storyItem(_ item: EngineStoryItem) -> Any {
    let views = item.views.map { views -> [Any] in
        [views.seenCount, views.reactedCount, views.forwardCount, views.seenPeers.map { $0.id.toInt64() }, views.reactions.map { [reaction($0.value), $0.count] as [Any] }, views.hasList]
    }
    let privacy = item.privacy.map { [String(describing: $0.base), $0.additionallyIncludePeers.map { $0.toInt64() }] as [Any] }
    var forward: Any = NSNull()
    switch item.forwardInfo {
    case let .known(peer, storyId, isModified): forward = ["known", peer.id.toInt64(), storyId, isModified] as [Any]
    case let .unknown(name, isModified): forward = ["unknown", name, isModified] as [Any]
    case nil: break
    }
    return ["id": item.id, "date": item.timestamp, "expires": item.expirationTimestamp, "media": media(item.media), "alternatives": item.alternativeMediaList.count,
        "areas": item.mediaAreas.count, "text": item.text, "entities": item.entities.map { [$0.range.lowerBound, $0.range.upperBound] },
        "views": optional(views), "privacy": optional(privacy),
        "flags": [item.isPinned, item.isExpired, item.isPublic, item.isPending, item.isCloseFriends, item.isContacts, item.isSelectedContacts, item.isForwardingDisabled, item.isEdited, item.isMy],
        "reaction": reaction(item.myReaction), "forward": forward, "music": optional(item.music.map { _ in true }),
        "author": optional(item.author?.id.toInt64()), "folders": optional(item.folderIds)] as [String: Any]
}

private func forwardsState(_ state: StoryStatsPublicForwardsContext.State) -> Any {
    let forwards = state.forwards.map { forward -> Any in
        switch forward {
        case let .message(message): return ["message", message.id.peerId.toInt64(), message.id.id, message.text, optional(message.author?.id.toInt64())] as [Any]
        case let .story(peer, item): return ["story", peer.id.toInt64(), storyItem(item)] as [Any]
        }
    }
    return [forwards, state.isLoadingMore, state.hasLoadedOnce, state.canLoadMore, state.count] as [Any]
}

private func channel(_ fields: [String: Any]) -> TelegramChannel {
    TelegramChannel(id: peerId(fields["peer"]!), accessHash: (fields["hash"] as? Int64).map { .personal($0) }, title: "Channel", username: nil, photo: [],
        creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func wait(_ condition: () -> Bool, seconds: Double = 20.0) {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

private func scripted(_ value: Any) -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    return .value(Data(value as! [UInt8]))
}

func observeLinkedStoryStatistics(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        var stories: [String: StoryStatsContext] = [:]
        var messages: [String: MessageStatsContext] = [:]
        var polls: [String: PollStatsContext] = [:]
        var forwards: [String: StoryStatsPublicForwardsContext] = [:]
        var latest: [String: Atomic<Any?>] = [:]
        let observers = DisposableSet()
        defer { observers.dispose() }
        func watch<T>(_ name: String, _ signal: Signal<T, NoError>, _ encode: @escaping (T) -> Any) {
            let value = Atomic<Any?>(value: nil)
            latest[name] = value
            observers.add(signal.start(next: { next in
                let encoded = encode(next)
                _ = value.swap(encoded)
            }))
        }
        func current(_ name: String) -> Any {
            optional(latest[name]!.with { $0 })
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "channel":
                let fields = action[1] as! [String: Any]
                let value = channel(fields)
                _ = try host.terminal(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: [value], update: { _, updated in updated })
                    if let datacenter = fields["dc"] as? Int32 {
                        tx.updatePeerCachedData(peerIds: [value.id], update: { _, _ in CachedChannelData().withUpdatedStatsDatacenterId(datacenter) })
                    }
                })
            case "bare":
                let id = peerId(action[1])
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.updatePeerCachedData(peerIds: [id], update: { _, _ in CachedChannelData().withUpdatedStatsDatacenterId(2) })
                })
            case "users": try host.seedUsers(action[1] as! [Int64], in: account)
            case "message":
                let id = MessageId(peerId: peerId(action[1]), namespace: Namespaces.Message.Cloud, id: action[2] as! Int32)
                let counts = action[3] as! [Int32]
                var attributes: [MessageAttribute] = []
                if !counts.isEmpty {
                    attributes = [ViewCountMessageAttribute(count: Int(counts[0])), ForwardCountMessageAttribute(count: Int(counts[1])),
                        ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: counts.dropFirst(2).map {
                            MessageReaction(value: .custom(Int64($0)), count: $0, chosenOrder: nil)
                        }, recentPeers: [], topPeers: [])]
                }
                let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [],
                    tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "", attributes: attributes, media: [])
                _ = try host.terminal(account.postbox.transaction { $0.addMessages([message], location: .Random) })
            case "enqueue": engine.enqueue(action[1] as! String, (action[2] as! [Any]).map(scripted))
            case "story":
                let name = action[1] as! String
                stories[name] = StoryStatsContext(account: account, peerId: peerId(action[2]), storyId: action[3] as! Int32)
                watch(name, stories[name]!.state) { optional($0.stats.map(storyStats)) }
            case "messageStats":
                let name = action[1] as! String
                messages[name] = MessageStatsContext(account: account, messageId: MessageId(peerId: peerId(action[2]), namespace: Namespaces.Message.Cloud, id: action[3] as! Int32))
                watch(name, messages[name]!.state) { optional($0.stats.map(messageStats)) }
            case "poll":
                let name = action[1] as! String
                polls[name] = PollStatsContext(account: account, messageId: MessageId(peerId: peerId(action[2]), namespace: Namespaces.Message.Cloud, id: action[3] as! Int32))
                watch(name, polls[name]!.state) { optional($0.stats.map { graph($0.votesGraph) }) }
            case "votes": polls[action[1] as! String]!.loadVotesGraph()
            case "forwards":
                let name = action[1] as! String
                let subject: StoryStatsPublicForwardsContext.Subject
                if action[2] as! String == "story" {
                    subject = .story(peerId: peerId(action[3]), id: action[4] as! Int32)
                } else {
                    subject = .message(messageId: MessageId(peerId: peerId(action[3]), namespace: Namespaces.Message.Cloud, id: action[4] as! Int32))
                }
                forwards[name] = StoryStatsPublicForwardsContext(account: account, subject: subject)
                watch(name, forwards[name]!.state, forwardsState)
            case "more": forwards[action[1] as! String]!.loadMore()
            case "reload": forwards[action[1] as! String]!.reload()
            case "detail":
                let name = action[1] as! String
                let value = makeGraph(action[2])
                let x = action[3] as! Int64
                let signal: Signal<StatsGraph?, NoError>
                if let context = stories[name] {
                    signal = context.loadDetailedGraph(value, x: x)
                } else if let context = messages[name] {
                    signal = context.loadDetailedGraph(value, x: x)
                } else {
                    signal = polls[name]!.loadDetailedGraph(value, x: x)
                }
                trace.append(try host.first(signal |> map { optional($0.map(graph)) }))
            case "loaded":
                let name = action[1] as! String
                wait({ !(current(name) is NSNull) })
                trace.append(current(name))
            case "until":
                let name = action[1] as! String
                let expected = action[2] as! NSObject
                wait({ (current(name) as! NSObject).isEqual(expected) })
                trace.append(current(name))
            case "forwardsUntil":
                let name = action[1] as! String
                let loading = action[2] as! Bool
                let count = action[3] as! Int
                wait({
                    guard let fields = latest[name]!.with({ $0 }) as? [Any] else { return false }
                    return fields[1] as! Bool == loading && fields[2] as! Bool && (fields[0] as! [Any]).count == count
                })
                trace.append(current(name))
            case "current": trace.append(current(action[1] as! String))
            case "settle": wait({ false }, seconds: action[1] as! Double)
            case "waitRequests":
                let method = action[1] as! String
                let count = action[2] as! Int
                wait({ engine.payloads(method).count >= count })
            case "equal":
                let lhs = action[2] as! [Any]
                let rhs = action[3] as! [Any]
                switch action[1] as! String {
                case "story":
                    func make(_ v: [Any]) -> StoryStats {
                        StoryStats(interactionsGraph: makeGraph(v[0]), interactionsGraphDelta: v[1] as! Int64, reactionsGraph: makeGraph(v[2]))
                    }
                    trace.append([make(lhs) == make(rhs), make(lhs).withUpdatedInteractionsGraph(make(rhs).interactionsGraph) == make(rhs)])
                case "message":
                    func make(_ v: [Any]) -> MessageStats {
                        MessageStats(views: v[0] as! Int, forwards: v[1] as! Int, reactions: v[2] as! Int, interactionsGraph: makeGraph(v[3]),
                            interactionsGraphDelta: v[4] as! Int64, reactionsGraph: makeGraph(v[5]))
                    }
                    trace.append([make(lhs) == make(rhs), make(lhs).withUpdatedInteractionsGraph(make(rhs).interactionsGraph) == make(rhs)])
                case "poll":
                    let left = PollStats(votesGraph: makeGraph(lhs[0]))
                    let right = PollStats(votesGraph: makeGraph(rhs[0]))
                    trace.append([left == right, left.withUpdatedVotesGraph(right.votesGraph) == right])
                default: throw CocoaError(.featureUnsupported)
                }
            case "parse":
                trace.append(try (action[1] as! [[UInt8]]).map { bytes -> Any in
                    guard let value = Api.parse(Buffer(data: Data(bytes))) as? Api.StatsGraph else { throw CocoaError(.coderReadCorrupt) }
                    let parsed = StatsGraph(apiStatsGraph: value)
                    return [graph(parsed), optional(parsed.token), parsed.isEmpty] as [Any]
                })
            case "release":
                let name = action[1] as! String
                stories[name] = nil
                messages[name] = nil
                polls[name] = nil
                forwards[name] = nil
            case "requests":
                let method = action[1] as! String
                requests[method] = engine.payloads(method).map { Array($0) }
            default: throw CocoaError(.featureUnsupported)
            }
        }
        observers.dispose()
        stories = [:]
        messages = [:]
        polls = [:]
        forwards = [:]
        wait({ false }, seconds: 0.1)
    }
    return ["trace": trace, "requests": requests]
}
#endif
