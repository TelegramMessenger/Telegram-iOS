#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedFillFields = [String: Any]

private func linkedFillRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedFillOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedFillPeerId(_ value: Any?) throws -> PeerId {
    PeerId(try linkedFillRequire(value as? Int64))
}

private func linkedFillPeer(_ fields: LinkedFillFields) throws -> Peer {
    let id = try linkedFillPeerId(fields["id"])
    let raw = id.id._internalGetInt64Value()
    let hash: TelegramPeerAccessHash? = (fields["hash"] as? Bool ?? true) ? .personal(raw + (id.namespace == Namespaces.Peer.CloudUser ? 1000 : 2000)) : nil
    let kind: String = try linkedFillRequire(fields["kind"] as? String)
    func channel(_ info: TelegramChannelInfo, _ flags: TelegramChannelFlags) -> TelegramChannel {
        TelegramChannel(id: id, accessHash: hash, title: kind, username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil,
            defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    }
    switch kind {
    case "user":
        return TelegramUser(id: id, accessHash: hash, firstName: "Seed", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "botforum":
        return TelegramUser(id: id, accessHash: hash, firstName: "Seed", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            subscriberCount: nil, verificationIconFileId: nil)
    case "group":
        return TelegramGroup(id: id, title: kind, photo: [], participantCount: 2, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "channel": return channel(.broadcast(.init(flags: [])), [])
    case "forum": return channel(.group(.init(flags: [])), [.isForum])
    case "monoforum": return channel(.broadcast(.init(flags: [])), [.isMonoforum])
    case "community":
        return TelegramCommunity(id: id, accessHash: hash, title: kind, photo: [], creationDate: 1, participationStatus: .member,
            flags: [], collapsedInDialogs: false, adminRights: nil, defaultBannedRights: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedFillRanges(_ set: IndexSet) -> [[Int]] {
    set.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
}

private func linkedFillSpace(_ value: Any?) throws -> MessageHistoryHoleOperationSpace {
    guard let fields = value as? [Any] else { return .everywhere }
    switch fields[0] as? String {
    case "tag": return .tag(MessageTags(rawValue: fields[1] as! UInt32))
    case "reaction":
        let tag = ReactionsMessageAttribute.messageTag(reaction: .builtin(fields[1] as! String))
        return .customTag(tag, (fields[2] as? UInt32).map { MessageTags(rawValue: $0) })
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedFillDirection(_ value: Any?, peerId: PeerId, namespace: Int32) throws -> MessageHistoryViewRelativeHoleDirection {
    let fields = try linkedFillRequire(value as? [Any])
    func id(_ index: Int) -> MessageId { MessageId(peerId: peerId, namespace: namespace, id: fields[index] as! Int32) }
    switch fields[0] as? String {
    case "range": return .range(start: id(1), end: id(2))
    case "around": return .aroundId(id(1))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedFillResult(_ result: FetchMessageHistoryHoleResult?) -> Any {
    guard let result else { return NSNull() }
    return ["removed": linkedFillRanges(result.removedIndices), "strict": linkedFillRanges(result.strictRemovedIndices),
        "peer": linkedFillOptional(result.actualPeerId?.toInt64()), "thread": linkedFillOptional(result.actualThreadId),
        "ids": result.ids.map { [$0.peerId.toInt64(), Int64($0.id)] }] as LinkedFillFields
}

private func linkedFillRow(_ message: Message) -> LinkedFillFields {
    var row: LinkedFillFields = ["id": message.id.id, "text": message.text]
    if let thread = message.threadId { row["thread"] = thread }
    if !message.tags.isEmpty { row["tags"] = message.tags.rawValue }
    if let version = message.attributes.compactMap({ $0 as? ChannelMessageStateVersionAttribute }).first { row["pts"] = version.pts }
    if message.stableVersion != 0 { row["version"] = message.stableVersion }
    return row
}

private func linkedFillSnapshot(_ input: LinkedFillFields, account: Account, host: OfflineAccountCase) throws -> [LinkedFillFields] {
    let watch = try (input["watch"] as? [Int64] ?? []).map { try linkedFillPeerId($0) }
    return try host.first(account.postbox.transaction { transaction in
        watch.map { peerId -> LinkedFillFields in
            var rows: [(Int32, LinkedFillFields)] = []
            transaction.withAllMessages(peerId: peerId, namespace: nil) { message in
                rows.append((message.id.id, linkedFillRow(message)))
                return true
            }
            var result: LinkedFillFields = ["rows": rows.sorted { $0.0 < $1.0 }.map { $0.1 }]
            result["holes"] = linkedFillRanges(transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud))
            result["anchor"] = linkedFillOptional(historyAnchorId(transaction: transaction, peerId: peerId))
            let files = input["watchFiles"] as? [Int64] ?? []
            if !files.isEmpty {
                result["files"] = files.map { transaction.getMedia(MediaId(namespace: Namespaces.Media.CloudFile, id: $0)) != nil }
            }
            let stories = input["watchStories"] as? [Int32] ?? []
            if !stories.isEmpty {
                result["stories"] = stories.map { transaction.getStory(id: StoryId(peerId: peerId, id: $0)) != nil }
            }
            let threads = input["watchThreads"] as? [Int64] ?? []
            if !threads.isEmpty {
                result["threads"] = threads.map { threadId -> Any in
                    linkedFillOptional(transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data
                        .get(MessageHistoryThreadData.self).map { $0.info.title })
                }
            }
            return result
        }
    })
}

private func linkedFillMessageId(_ value: Any?) throws -> MessageId {
    let fields = try linkedFillRequire(value as? [Any])
    return MessageId(peerId: try linkedFillPeerId(fields[0]), namespace: Namespaces.Message.Cloud, id: try linkedFillRequire(fields[1] as? Int32))
}

private func linkedFillRecord(_ fields: LinkedFillFields) throws -> StoreMessage {
    let peerId = try linkedFillPeerId(fields["peer"])
    let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: try linkedFillRequire(fields["id"] as? Int32))
    let attributes: [MessageAttribute] = (fields["reaction"] as? String).map {
        [ReactionsMessageAttribute(canViewList: false, isTags: true, reactions: [MessageReaction(value: .builtin($0), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])]
    } ?? []
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: fields["thread"] as? Int64,
        timestamp: try linkedFillRequire(fields["date"] as? Int32), flags: [], tags: MessageTags(rawValue: fields["tags"] as? UInt32 ?? 0),
        globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "local \(id.id)", attributes: attributes, media: [])
}

private func linkedFillWait(_ condition: String, _ ready: () throws -> Bool) throws {
    let deadline = Date().addingTimeInterval(30)
    while try !ready() {
        if Date() >= deadline {
            throw NSError(domain: "history-fill: \(condition) not met", code: 0)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedFillState(_ value: [Any], transaction: Transaction) {
    transaction.setPeerChatState(PeerId(value[0] as! Int64), state: ChannelState(pts: value[1] as! Int32, invalidatedPts: nil,
        synchronizedUntilMessageId: nil))
}

private func linkedFillAnotherProcess(_ operations: [LinkedFillFields], account: Account, host: OfflineAccountCase) throws {
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try linkedFillRequire(.init(data: Data(count: 32))),
        salt: try linkedFillRequire(.init(data: Data(count: 16))))
    var postbox: Postbox? = try host.first(openPostbox(basePath: account.basePath + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration,
        encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: false, isTemporary: false,
        isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    if let other = postbox {
        try linkedFillApply(operations, account: account, host: host, postbox: other)
        other.mediaBox.dataQueue.sync {}
    }
    postbox = nil
    Postbox.sharedQueue.sync {}
}

private func linkedFillApply(_ operations: [LinkedFillFields], account: Account, host: OfflineAccountCase, postbox: Postbox? = nil) throws {
    let target: Postbox = postbox ?? account.postbox
    for operation in operations {
        if let external = operation["external"] as? [LinkedFillFields] {
            try linkedFillAnotherProcess(external, account: account, host: host)
            continue
        }
        let state = operation["state"] as? [Any]
        let store = try (operation["store"] as? LinkedFillFields).map(linkedFillRecord)
        let edit = try (operation["edit"] as? [Any]).map { try linkedFillMessageId($0) }
        let delete = try (operation["delete"] as? [Any]).map { try linkedFillMessageId($0) }
        if let maximum = operation["maximum"] as? Double {
            FetchedAnswerAge.maximum = maximum
        }
        _ = try host.first(target.transaction { transaction -> Bool in
            if let state {
                linkedFillState(state, transaction: transaction)
            }
            if let store {
                _ = transaction.addMessages([store], location: .Random)
            }
            if let edit {
                transaction.updateMessage(edit, update: { current in
                    .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId,
                        groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: [],
                        tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: nil,
                        authorId: nil, text: "edited \(current.id.id)", attributes: current.attributes, media: current.media))
                })
            }
            if let delete {
                _internal_deleteMessages(transaction: transaction, mediaBox: account.postbox.mediaBox, ids: [delete])
            }
            return true
        })
    }
}

func observeLinkedHistoryFill(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: LinkedFillFields = [:]
    ProvedHistoryWrites.set(input["writes"] as? String == "lean" ? .lean : .swift)
    let previousMaximum = FetchedAnswerAge.maximum
    defer {
        ProvedHistoryWrites.set(.swift)
        FetchedAnswerAge.maximum = previousMaximum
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
            Logger.shared.tapTags = ["State", "fetchMessageHistoryHole"]
            Logger.shared.tap = { _, line in
                if line.contains(needle) {
                    _ = logged.modify { $0 + [line] }
                }
            }
        }
        let peers = try (input["peers"] as? [LinkedFillFields] ?? []).map(linkedFillPeer)
        let records = try (input["messages"] as? [LinkedFillFields] ?? []).map(linkedFillRecord)
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            if input["authorized"] as? Bool ?? true {
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                    state: nil, invalidatedChannels: []))
            }
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            for state in input["states"] as? [[Any]] ?? [] {
                linkedFillState(state, transaction: transaction)
            }
            _ = transaction.addMessages(records, location: .Random)
            for anchor in input["anchors"] as? [[Any]] ?? [] {
                setHistoryAnchor(transaction: transaction, peerId: PeerId(anchor[0] as! Int64), anchor: .id(anchor[1] as! Int32))
            }
            return true
        })
        let replies: [String: [Any]] = input["replies"] as? [String: [Any]] ?? [:]
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try linkedFillRequire(value as? [UInt8])))
            })
        }
        let methods = input["methods"] as? [String] ?? []
        var seen: [String: Int] = [:]
        var fills: [LinkedFillFields] = []
        let pending = PendingMessageReferences()
        for fill in input["fills"] as? [LinkedFillFields] ?? [] {
            let namespace = fill["namespace"] as? Int32 ?? Namespaces.Message.Cloud
            let peerInput: FetchMessageHistoryHoleThreadInput
            let directionPeer: PeerId
            if let source = fill["fromChannel"] as? [Any] {
                let peerId = try linkedFillPeerId(source[0])
                peerInput = .threadFromChannel(channelMessageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: source[1] as! Int32))
                directionPeer = peerId
            } else {
                directionPeer = try linkedFillPeerId(fill["peer"])
                peerInput = .direct(peerId: directionPeer, threadId: fill["thread"] as? Int64)
            }
            let space = try linkedFillSpace(fill["space"])
            FetchedAnswerAge.maximum = (fill["stale"] as? Bool ?? false) ? -1.0 : previousMaximum
            let signal = fetchMessageHistoryHole(accountPeerId: account.peerId, source: .network(account.network), postbox: account.postbox,
                peerInput: peerInput, namespace: namespace, direction: try linkedFillDirection(fill["direction"], peerId: directionPeer, namespace: namespace),
                space: space, count: try linkedFillRequire(fill["count"] as? Int), pendingReferences: pending)
            let loading = try (fill["loading"] as? [[Any]] ?? []).map { try linkedFillMessageId($0) }
            let hold = fill["hold"] as? LinkedFillFields
            let group = DispatchGroup()
            var heldCount = 0
            var heldMethod = ""
            if let hold {
                heldMethod = try linkedFillRequire(hold["method"] as? String)
                heldCount = engine.payloads(heldMethod).count
                group.enter()
                engine.enqueue(heldMethod, [.after(group, delay: .milliseconds(0), Data(try linkedFillRequire(hold["reply"] as? [UInt8])))])
            }
            if let route = fill["route"] as? LinkedFillFields {
                let data = Data(try linkedFillRequire(route["reply"] as? [UInt8]))
                engine.route(try linkedFillRequire(route["method"] as? String)) { _ in
                    FetchedAnswerAge.maximum = previousMaximum
                    return .value(data)
                }
            }
            let outcome = Atomic<FetchMessageHistoryHoleResult??>(value: nil)
            let completed = Atomic<Bool>(value: false)
            let loggedBefore = logged.with { $0.count }
            let disposable = signal.startStrict(next: { result in
                _ = outcome.swap(.some(result))
            }, completed: {
                _ = completed.swap(true)
            })
            defer { disposable.dispose() }
            var entry: LinkedFillFields = [:]
            if fill["authorizeLater"] as? Bool ?? false {
                _ = try host.first(account.postbox.transaction { _ -> Bool in true })
                entry["before"] = ["result": outcome.with({ $0 != nil }) || completed.with({ $0 }) ? "finished" : "waiting",
                    "requests": methods.reduce(0) { $0 + engine.payloads($1).count }] as LinkedFillFields
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                        state: nil, invalidatedChannels: []))
                    return true
                })
            }
            if let hold {
                try linkedFillWait("held \(heldMethod) sent") { engine.payloads(heldMethod).count > heldCount }
                if hold["followUp"] as? Bool ?? false {
                    try linkedFillWait("result before the follow-up") { outcome.with { $0 != nil } }
                }
                entry["heldResult"] = outcome.with { $0 != nil }
                entry["heldLoading"] = loading.map { pending.hasLoadingReferences(messageId: $0) }
                do {
                    try linkedFillApply(hold["during"] as? [LinkedFillFields] ?? [], account: account, host: host)
                } catch {
                    group.leave()
                    throw error
                }
                group.leave()
            }
            if fill["never"] as? Bool ?? false {
                try linkedFillWait("fill \(fills.count) gave up") { logged.with { $0.count > loggedBefore } }
                entry["result"] = completed.with({ $0 }) || outcome.with({ $0 != nil }) ? "finished" : "waiting"
            } else {
                try linkedFillWait("fill \(fills.count) finished") { outcome.with { $0 != nil } || completed.with { $0 } }
                if let finished = outcome.with({ $0 }) {
                    entry["result"] = linkedFillResult(finished)
                } else {
                    entry["result"] = "completed without a value"
                }
            }
            let awaited: [String: Int] = fill["await"] as? [String: Int] ?? [:]
            let stored = try (fill["awaitStored"] as? [[Any]] ?? []).map { try linkedFillMessageId($0) }
            try linkedFillWait("fill \(fills.count) follow-ups") {
                let ready = try host.first(account.postbox.transaction { transaction in stored.allSatisfy { transaction.getMessage($0) != nil } })
                return ready && awaited.allSatisfy { engine.payloads($0.key).count >= $0.value } && !loading.contains { pending.hasLoadingReferences(messageId: $0) }
            }
            if !loading.isEmpty {
                entry["loading"] = loading.map { pending.hasLoadingReferences(messageId: $0) }
            }
            var requests: LinkedFillFields = [:]
            for method in methods {
                let payloads = engine.payloads(method)
                let start = seen[method] ?? 0
                if payloads.count > start {
                    requests[method] = payloads[start...].map { Array($0) }
                    seen[method] = payloads.count
                }
            }
            entry["requests"] = requests
            fills.append(entry)
        }
        output["fills"] = fills
        if input["logged"] != nil {
            output["logged"] = logged.with { $0 }
        }
        output["peers"] = try linkedFillSnapshot(input, account: account, host: host)
    }
    return output
}
#endif
