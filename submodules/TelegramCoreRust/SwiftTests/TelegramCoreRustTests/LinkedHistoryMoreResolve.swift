#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import TelegramApi

private typealias LinkedResolveFields = [String: Any]

private func linkedResolveRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedResolvePeerId(_ value: Any?) throws -> PeerId {
    PeerId(try linkedResolveRequire(value as? Int64))
}

private func linkedResolvePeer(_ id: PeerId, monoforum: Bool) -> Peer {
    let raw = id.id._internalGetInt64Value()
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "Seed", lastName: nil, username: nil, phone: nil,
            photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Seed", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    default:
        return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Seed", username: nil, photo: [], creationDate: 1,
            version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: monoforum ? [.isMonoforum] : [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
    }
}

private func linkedResolveParsed<T>(_ value: Any?) throws -> [T] {
    try (value as? [[UInt8]] ?? []).map { bytes in
        try linkedResolveRequire(Api.parse(TelegramApi.Buffer(data: Data(bytes))) as? T)
    }
}

private func linkedResolveAttributes(_ fields: LinkedResolveFields, peerId: PeerId) throws -> [MessageAttribute] {
    var attributes: [MessageAttribute] = []
    if let target = fields["replacement"] as? [Any] {
        attributes.append(EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: MessageId(
            peerId: try linkedResolvePeerId(target[0]), namespace: Namespaces.Message.Cloud, id: try linkedResolveRequire(target[1] as? Int32)),
            receiverId: 0))
    }
    if let target = fields["reply"] as? [Any] {
        attributes.append(ReplyMessageAttribute(messageId: MessageId(peerId: try linkedResolvePeerId(target[0]),
            namespace: Namespaces.Message.Cloud, id: try linkedResolveRequire(target[1] as? Int32)), threadMessageId: nil, quote: nil,
            isQuote: false, innerSubject: nil))
    }
    return attributes
}

private func linkedResolveMessage(_ fields: LinkedResolveFields) throws -> StoreMessage {
    let peerId = try linkedResolvePeerId(fields["peer"])
    let attributes = try linkedResolveAttributes(fields, peerId: peerId)
    if let id = fields["id"] as? Int32 {
        return StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil,
            globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: peerId, text: "source", attributes: attributes, media: [])
    }
    return StoreMessage(peerId: peerId, namespace: Namespaces.Message.Cloud, customStableId: nil, globallyUniqueId: 7,
        groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
        authorId: peerId, text: "unsent", attributes: attributes, media: [])
}

private func linkedResolveSpace(_ value: Any?) throws -> MessageHistoryHoleOperationSpace {
    guard let fields = value as? [Any] else { return .everywhere }
    switch fields[0] as? String {
    case "tag": return .tag(MessageTags(rawValue: fields[1] as! UInt32))
    case "reaction":
        return .customTag(ReactionsMessageAttribute.messageTag(reaction: .builtin(fields[1] as! String)),
            (fields[2] as? UInt32).map { MessageTags(rawValue: $0) })
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedResolveDirection(_ value: Any?, peerId: PeerId) throws -> MessageHistoryViewRelativeHoleDirection {
    let fields = try linkedResolveRequire(value as? [Any])
    func id(_ index: Int) -> MessageId { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: fields[index] as! Int32) }
    switch fields[0] as? String {
    case "range": return .range(start: id(1), end: id(2))
    case "around": return .aroundId(id(1))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedResolveRequests(_ input: LinkedResolveFields, engine: ScriptedEngine) -> LinkedResolveFields {
    var requests: LinkedResolveFields = [:]
    for method in input["methods"] as? [String] ?? [] {
        requests[method] = engine.payloads(method).map { Array($0) }
    }
    return requests
}

private func linkedResolveAll(_ input: LinkedResolveFields) throws -> Any {
    let chats: [Api.Chat] = try linkedResolveParsed(input["chats"])
    let users: [Api.User] = try linkedResolveParsed(input["users"])
    return AccumulatedPeers(chats: chats, users: users).allIds.map { $0.toInt64() }.sorted()
}

private func linkedResolveList(_ list: FetchedChatList?) -> Any {
    guard let list else { return NSNull() }
    return ["groups": list.peerGroupIds.map { [$0.key.toInt64(), Int64($0.value.rawValue)] }.sorted { $0[0] < $1[0] },
        "chats": list.chatPeerIds.map { $0.toInt64() }, "pinned": list.pinnedItemIds.map { $0.map { $0.toInt64() } as Any } ?? NSNull(),
        "summaries": list.folderSummaries.map { [Int32($0.key.rawValue), $0.value.all.messageCount, $0.value.all.chatCount] }
            .sorted { $0[0] < $1[0] }] as LinkedResolveFields
}

private func linkedResolveAuthorize(account: Account, host: OfflineAccountCase) throws {
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
            state: nil, invalidatedChannels: []))
        return true
    })
}

private func linkedResolvePage(_ input: LinkedResolveFields, account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> LinkedResolveFields {
    let signal: Signal<Any, NoError>
    if input["retries"] as? Bool ?? true {
        signal = fetchChatList(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, location: .general,
            upperBound: .absoluteUpperBound(), hash: 0, limit: 100)
        |> map { linkedResolveList($0) }
    } else {
        signal = fetchChatListAttempt(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, location: .general,
            upperBound: .absoluteUpperBound(), hash: 0, limit: 100, retries: false, resolvesEmoji: false)
        |> map { linkedResolveList($0) }
        |> `catch` { error -> Signal<Any, NoError> in
            .single(["error": error.errorDescription ?? ""] as LinkedResolveFields)
        }
    }
    var result: LinkedResolveFields = [:]
    if input["authorizeLater"] as? Bool ?? false {
        let value = Atomic<Any?>(value: nil)
        let disposable = signal.start(next: { next in
            _ = value.swap(next)
        })
        defer { disposable.dispose() }
        _ = try host.first(account.postbox.transaction { _ -> Bool in true })
        result["before"] = ["finished": value.with({ $0 != nil }),
            "requests": (input["methods"] as? [String] ?? []).reduce(0) { $0 + engine.payloads($1).count }] as LinkedResolveFields
        try linkedResolveAuthorize(account: account, host: host)
        let deadline = Date().addingTimeInterval(30)
        while value.with({ $0 == nil }) {
            if Date() >= deadline {
                throw NSError(domain: "history-resolve: page after authorization not met", code: 0)
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        result["page"] = value.with { $0 } ?? NSNull()
    } else {
        result["page"] = try host.first(signal)
    }
    return result
}

private func linkedResolveRun(_ input: LinkedResolveFields, account: Account, engine: ScriptedEngine, host: OfflineAccountCase, output: inout LinkedResolveFields) throws {
    let source = FetchMessageHistoryHoleSource.network(account.network)
    switch input["kind"] as? String {
    case "page":
        output.merge(try linkedResolvePage(input, account: account, engine: engine, host: host)) { _, new in new }
    case "emoji":
        let files = input["files"] as? [Int64] ?? []
        var results: [LinkedResolveFields] = []
        for fileId in files {
            let value = try host.first(resolveUnknownEmojiFiles(postbox: account.postbox, source: source, messages: [],
                reactions: [.builtin("👍"), .custom(fileId)], result: fileId))
            let stored = try host.first(account.postbox.transaction { transaction -> Bool in
                transaction.getMedia(MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)) != nil
            })
            results.append(["result": value, "stored": stored])
        }
        output["files"] = results
    case "resolve":
        let messages = try (input["messages"] as? [LinkedResolveFields] ?? []).map(linkedResolveMessage)
        let signal: Signal<[[Any]], NoError> = withResolvedAssociatedMessages(postbox: account.postbox, source: source,
            accountPeerId: account.peerId, parsedPeers: AccumulatedPeers(), storeMessages: messages, resolveThreads: false,
            { transaction, _, additional -> [[Any]] in
                additional.map { message -> [Any] in
                    guard case let .Id(id) = message.id else { return [] }
                    return [id.peerId.toInt64(), id.id, message.text]
                }
            })
        output["additional"] = try host.first(signal).sorted {
            ($0[0] as! Int64, $0[1] as! Int32) < ($1[0] as! Int64, $1[1] as! Int32)
        }
    case "request":
        var cases: [LinkedResolveFields] = []
        for fields in input["cases"] as? [LinkedResolveFields] ?? [] {
            let peerId = try linkedResolvePeerId(fields["peer"])
            let peer = linkedResolvePeer(peerId, monoforum: fields["monoforum"] as? Bool ?? false)
            let subPeer = (fields["subPeer"] as? Int64).map { linkedResolvePeer(PeerId($0), monoforum: false) }
            let bounds = (fields["bounds"] as? [Int32]).map {
                HistoryFillBounds(offsetId: $0[0], addOffset: $0[1], maxId: $0[2], minId: $0[3])
            }
            let method: String = try linkedResolveRequire(fields["method"] as? String)
            let previous = engine.payloads(method).count
            let build = historyFillRequest(accountPeerId: account.peerId, source: source, peer: peer,
                inputPeer: try linkedResolveRequire(forceApiInputPeer(peer)), subPeer: subPeer, hash: 9,
                peerInput: fields["fromChannel"] as? Bool ?? false
                    ? .threadFromChannel(channelMessageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud,
                        id: Int32(try linkedResolveRequire(fields["thread"] as? Int64))))
                    : .direct(peerId: peerId, threadId: fields["thread"] as? Int64),
                direction: try linkedResolveDirection(fields["direction"], peerId: peerId), space: try linkedResolveSpace(fields["space"]),
                count: try linkedResolveRequire(fields["count"] as? Int), coreBounds: bounds)
            guard let build else {
                cases.append(["built": false])
                continue
            }
            engine.enqueue(method, [.error("FIXTURE_END")])
            _ = try host.terminal(build.request |> map { _ in true } |> `catch` { _ -> Signal<Bool, NoError> in .single(false) })
            cases.append(["built": true, "implicit": build.implicitelyFillHole,
                "range": [build.minMaxRange.lowerBound, build.minMaxRange.upperBound],
                "sent": engine.payloads(method).dropFirst(previous).map { Array($0) }])
        }
        output["cases"] = cases
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedHistoryMoreResolve(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: LinkedResolveFields = [:]
    if input["kind"] as? String == "allIds" {
        output["ids"] = try linkedResolveAll(input)
        return output
    }
    let logged = Atomic<[String]>(value: [])
    try host.withAccount { account, engine in
        let previousTags = Logger.shared.tapTags
        let previousTap = Logger.shared.tap
        defer {
            Logger.shared.tapTags = previousTags
            Logger.shared.tap = previousTap
        }
        if let needle = input["logged"] as? String {
            Logger.shared.tapTags = ["State"]
            Logger.shared.tap = { _, line in
                if line.contains(needle) {
                    _ = logged.modify { $0 + [line] }
                }
            }
        }
        let peers = try (input["peers"] as? [Int64] ?? []).map { raw in
            linkedResolvePeer(PeerId(raw), monoforum: false)
        }
        if input["authorizeLater"] as? Bool != true {
            try linkedResolveAuthorize(account: account, host: host)
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            return true
        })
        let replies: [String: [Any]] = input["replies"] as? [String: [Any]] ?? [:]
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try linkedResolveRequire(value as? [UInt8])))
            })
        }
        try linkedResolveRun(input, account: account, engine: engine, host: host, output: &output)
        output["requests"] = linkedResolveRequests(input, engine: engine)
        if input["logged"] != nil {
            output["logged"] = logged.with { $0 }.sorted()
        }
    }
    return output
}
#endif
