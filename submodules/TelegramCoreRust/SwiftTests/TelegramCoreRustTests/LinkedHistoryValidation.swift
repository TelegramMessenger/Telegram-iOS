#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedCheckFields = [String: Any]

private func linkedCheckRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedCheckPeerId(_ value: Any?) throws -> PeerId {
    PeerId(try linkedCheckRequire(value as? Int64))
}

private func linkedCheckPeer(_ fields: LinkedCheckFields) throws -> Peer {
    let id = try linkedCheckPeerId(fields["id"])
    let raw = id.id._internalGetInt64Value()
    let hash: TelegramPeerAccessHash? = (fields["hash"] as? Bool ?? true) ? .personal(raw + (id.namespace == Namespaces.Peer.CloudUser ? 1000 : 2000)) : nil
    let kind: String = try linkedCheckRequire(fields["kind"] as? String)
    switch kind {
    case "user":
        return TelegramUser(id: id, accessHash: hash, firstName: "Seed", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "community":
        return TelegramCommunity(id: id, accessHash: hash, title: kind, photo: [], creationDate: 1, participationStatus: .member,
            flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
    case "channel", "forum":
        return TelegramChannel(id: id, accessHash: hash, title: kind, username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: kind == "forum" ? .group(.init(flags: [])) : .broadcast(.init(flags: [])),
            flags: kind == "forum" ? [.isForum] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
            defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedCheckNamespace(_ value: Any?) throws -> MessageId.Namespace {
    switch value as? String {
    case nil: return Namespaces.Message.Cloud
    case "scheduled": return Namespaces.Message.ScheduledCloud
    case "quick": return Namespaces.Message.QuickReplyCloud
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedCheckMessageId(_ value: Any?) throws -> MessageId {
    let fields = try linkedCheckRequire(value as? [Any])
    return MessageId(peerId: try linkedCheckPeerId(fields[0]),
        namespace: try linkedCheckNamespace(fields.count > 2 ? fields[2] : nil),
        id: try linkedCheckRequire(fields[1] as? Int32))
}

private func linkedCheckRecord(_ fields: LinkedCheckFields) throws -> StoreMessage {
    let peerId = try linkedCheckPeerId(fields["peer"])
    let id = MessageId(peerId: peerId, namespace: try linkedCheckNamespace(fields["space"]), id: try linkedCheckRequire(fields["id"] as? Int32))
    var attributes: [MessageAttribute] = []
    if let pts = fields["pts"] as? Int32 {
        attributes.append(ChannelMessageStateVersionAttribute(pts: pts))
    }
    if let edited = fields["edited"] as? Int32 {
        attributes.append(EditedMessageAttribute(date: edited, isHidden: false))
    }
    var localTags: LocalMessageTags = []
    if fields["live"] as? Bool == true {
        localTags.insert(.OutgoingLiveLocation)
    }
    var forwardInfo: StoreMessageForwardInfo?
    if fields["forwarded"] as? Bool == true {
        forwardInfo = StoreMessageForwardInfo(authorId: peerId, sourceId: nil, sourceMessageId: nil, date: 9, authorSignature: "s", psaType: nil, flags: [])
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: fields["group"] as? Int64, threadId: fields["thread"] as? Int64,
        timestamp: try linkedCheckRequire(fields["date"] as? Int32), flags: [], tags: MessageTags(rawValue: fields["tags"] as? UInt32 ?? 0),
        globalTags: [], localTags: localTags, forwardInfo: forwardInfo, authorId: nil, text: "local \(id.id)", attributes: attributes, media: [])
}

private func linkedCheckWait(_ condition: String, _ ready: () throws -> Bool) throws {
    let deadline = Date().addingTimeInterval(30)
    while try !ready() {
        if Date() >= deadline {
            throw NSError(domain: "history-validation: \(condition) not met", code: 0)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedCheckPause(_ seconds: Double) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedCheckAnotherProcess(_ operations: [LinkedCheckFields], account: Account, host: OfflineAccountCase) throws {
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try linkedCheckRequire(.init(data: Data(count: 32))),
        salt: try linkedCheckRequire(.init(data: Data(count: 16))))
    var postbox: Postbox? = try host.first(openPostbox(basePath: account.basePath + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration,
        encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: false, isTemporary: false,
        isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    if let other = postbox {
        try linkedCheckApply(operations, account: account, host: host, postbox: other)
        other.mediaBox.dataQueue.sync {}
    }
    postbox = nil
    Postbox.sharedQueue.sync {}
}

private func linkedCheckApply(_ operations: [LinkedCheckFields], account: Account, host: OfflineAccountCase, postbox: Postbox? = nil) throws {
    let target: Postbox = postbox ?? account.postbox
    for operation in operations {
        if let external = operation["external"] as? [LinkedCheckFields] {
            try linkedCheckAnotherProcess(external, account: account, host: host)
            continue
        }
        if let maximum = operation["maximum"] as? Double {
            FetchedAnswerAge.maximum = maximum
        }
        let store = try (operation["store"] as? LinkedCheckFields).map(linkedCheckRecord)
        let delete = try (operation["delete"] as? [Any]).map { try linkedCheckMessageId($0) }
        let state = operation["state"] as? [Any]
        let peers = try (operation["peer"] as? LinkedCheckFields).map(linkedCheckPeer)
        let hole = operation["hole"] as? [Any]
        _ = try host.first(target.transaction { transaction -> Bool in
            if let peers {
                updatePeersCustom(transaction: transaction, peers: [peers], update: { _, updated in updated })
            }
            if let store {
                _ = transaction.addMessages([store], location: .Random)
            }
            if let delete {
                _internal_deleteMessages(transaction: transaction, mediaBox: target.mediaBox, ids: [delete])
            }
            if let hole {
                transaction.addHole(peerId: PeerId(hole[0] as! Int64), threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere,
                    range: (hole[1] as! Int32) ... (hole[2] as! Int32))
            }
            if let state {
                transaction.setPeerChatState(PeerId(state[0] as! Int64),
                    state: ChannelState(pts: state[1] as! Int32, invalidatedPts: state[2] as? Int32, synchronizedUntilMessageId: nil))
            }
            return true
        })
    }
}

private func linkedCheckView(_ fields: LinkedCheckFields, account: Account, host: OfflineAccountCase) throws -> (MessageHistoryView, ChatLocationInput) {
    let peerId = try linkedCheckPeerId(fields["peer"])
    let location = ChatLocationInput.peer(peerId: peerId, threadId: fields["thread"] as? Int64)
    let tag: HistoryViewInputTag?
    if fields["custom"] as? Bool == true {
        tag = .customTag(ReactionsMessageAttribute.messageTag(reaction: .builtin("x")), nil)
    } else {
        tag = (fields["tag"] as? UInt32).map { .tag(MessageTags(rawValue: $0)) }
    }
    let namespace = try linkedCheckNamespace(fields["space"])
    let namespaces: MessageIdNamespaces = fields["space"] == nil
        ? .not(Set([Namespaces.Message.ScheduledCloud, Namespaces.Message.ScheduledLocal, Namespaces.Message.QuickReplyCloud, Namespaces.Message.QuickReplyLocal]))
        : .just(Set([namespace]))
    let signal: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>
    if let anchor = fields["loading"] as? Int32 {
        signal = account.postbox.aroundIdMessageHistoryViewForLocation(location, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 200,
            messageId: MessageId(peerId: peerId, namespace: namespace, id: anchor), topTaggedMessageIdNamespaces: [], tag: tag,
            appendMessagesFromTheSameGroup: false, namespaces: namespaces, orderStatistics: [], additionalData: [.peerChatState(peerId)],
            includeAnchorWhileLoading: true)
    } else {
        signal = account.postbox.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: Set(), count: 200, trackHoles: false, clipHoles: false, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [],
            tag: tag, appendMessagesFromTheSameGroup: fields["grouped"] as? Bool ?? false, namespaces: namespaces, orderStatistics: [],
            additionalData: [.peerChatState(peerId)])
    }
    return (try host.first(signal |> map { $0.0 } |> take(1)), location)
}

private func linkedCheckRow(_ message: Message) -> LinkedCheckFields {
    var row: LinkedCheckFields = ["id": message.id.id, "text": message.text]
    if let version = message.attributes.compactMap({ $0 as? ChannelMessageStateVersionAttribute }).first { row["pts"] = version.pts }
    if let edited = message.attributes.compactMap({ $0 as? EditedMessageAttribute }).first { row["edited"] = edited.date }
    if !message.tags.isEmpty { row["tags"] = message.tags.rawValue }
    if message.localTags.contains(.OutgoingLiveLocation) { row["live"] = true }
    if let thread = message.threadId { row["thread"] = thread }
    if let forward = message.forwardInfo { row["forwarded"] = [forward.date as Any, (forward.authorSignature ?? "") as Any] }
    if message.id.namespace == Namespaces.Message.ScheduledCloud { row["space"] = "scheduled" }
    if message.id.namespace == Namespaces.Message.QuickReplyCloud { row["space"] = "quick" }
    if message.stableVersion != 0 { row["version"] = message.stableVersion }
    return row
}

func observeLinkedHistoryValidation(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: LinkedCheckFields = [:]
    let previousMaximum = FetchedAnswerAge.maximum
    defer { FetchedAnswerAge.maximum = previousMaximum }
    let logged = Atomic<Int>(value: 0)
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
                    _ = logged.modify { $0 + 1 }
                }
            }
        }
        let peers = try (input["peers"] as? [LinkedCheckFields] ?? []).map(linkedCheckPeer)
        let records = try (input["messages"] as? [LinkedCheckFields] ?? []).map(linkedCheckRecord)
        let states = input["states"] as? [[Any]] ?? []
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                state: input["core"] as? Bool == true ? AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0) : nil, invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            _ = transaction.addMessages(records, location: .Random)
            return true
        })
        try linkedCheckApply(states.map { ["state": $0] }, account: account, host: host)
        let replies: [String: [Any]] = input["replies"] as? [String: [Any]] ?? [:]
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try linkedCheckRequire(value as? [UInt8])))
            })
        }
        for (method, script) in input["routes"] as? [String: [[[UInt8]]]] ?? [:] {
            engine.route(method) { payload in
                if let pair = script.first(where: { $0[0] == Array(payload) }) {
                    return .value(Data(pair[1]))
                }
                return .error("UNROUTED_REQUEST")
            }
        }
        let methods = input["methods"] as? [String] ?? []
        var seen: [String: Int] = [:]
        let queue = Queue()
        var contexts: HistoryViewStateValidationContexts?
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-validation-\(UUID().uuidString)")
        var accountManager: AccountManager<TelegramAccountManagerTypes>?
        var stateManager: AccountStateManager?
        if input["core"] as? Bool == true {
            account.network.shouldKeepConnection.set(.single(true))
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false,
                removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current },
                finishInitialization: {}))
            accountManager = manager
            stateManager = AccountStateManager(accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network,
                callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil,
                auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, useLeanSyncCore: true)
        }
        defer {
            stateManager = nil
            if let accountManager {
                host.drainManager(accountManager)
                try? FileManager.default.removeItem(at: directory)
            }
        }
        queue.sync {
            contexts = HistoryViewStateValidationContexts(queue: queue, postbox: account.postbox, network: account.network, accountPeerId: account.peerId,
                stateManager: stateManager)
        }
        let validation = try linkedCheckRequire(contexts)
        var steps: [LinkedCheckFields] = []
        for step in input["steps"] as? [LinkedCheckFields] ?? [] {
            var entry: LinkedCheckFields = [:]
            FetchedAnswerAge.maximum = (step["stale"] as? Bool ?? false) ? -1.0 : previousMaximum
            let group = DispatchGroup()
            let hold = step["hold"] as? LinkedCheckFields
            var heldMethod = ""
            var heldCount = 0
            if let hold {
                heldMethod = try linkedCheckRequire(hold["method"] as? String)
                heldCount = engine.payloads(heldMethod).count
                group.enter()
                engine.enqueue(heldMethod, [.after(group, delay: .milliseconds(0), Data(try linkedCheckRequire(hold["reply"] as? [UInt8])))])
                engine.enqueue(heldMethod, try (hold["then"] as? [[UInt8]] ?? []).map { .value(Data($0)) })
            }
            if let operations = step["ops"] as? [LinkedCheckFields] {
                try linkedCheckApply(operations, account: account, host: host)
            }
            func show(_ fields: LinkedCheckFields) throws -> [Int32] {
                let (view, location) = try linkedCheckView(fields, account: account, host: host)
                let id = try linkedCheckRequire(fields["view"] as? Int32)
                queue.sync {
                    validation.updateView(id: id, view: view, location: location)
                }
                return view.entries.map { $0.message.id.id }
            }
            func drop(_ id: Int32) {
                queue.sync {
                    validation.updateView(id: id, view: nil, location: nil)
                }
            }
            if let fields = step["view"] as? LinkedCheckFields {
                entry["entries"] = try show(fields)
            }
            if let id = step["drop"] as? Int32 {
                drop(id)
            }
            if let hold {
                try linkedCheckWait("the held request") { engine.payloads(heldMethod).count > heldCount }
                do {
                    for operation in hold["during"] as? [LinkedCheckFields] ?? [] {
                        if let fields = operation["view"] as? LinkedCheckFields {
                            _ = try show(fields)
                        } else if let id = operation["drop"] as? Int32 {
                            drop(id)
                        } else {
                            try linkedCheckApply([operation], account: account, host: host)
                        }
                    }
                } catch {
                    group.leave()
                    throw error
                }
                group.leave()
            }
            let awaited: [String: Int] = step["await"] as? [String: Int] ?? [:]
            try linkedCheckWait("requests \(awaited)") { awaited.allSatisfy { engine.payloads($0.key).count >= $0.value } }
            let versions = step["awaitPts"] as? [[Any]] ?? []
            try linkedCheckWait("pts \(versions)") {
                try host.first(account.postbox.transaction { transaction in
                    versions.allSatisfy { value in
                        let id = MessageId(peerId: PeerId(value[0] as! Int64), namespace: Namespaces.Message.Cloud, id: value[1] as! Int32)
                        return transaction.getMessage(id)?.attributes.compactMap({ $0 as? ChannelMessageStateVersionAttribute }).first?.pts == value[2] as? Int32
                    }
                })
            }
            let gone = try (step["awaitGone"] as? [[Any]] ?? []).map { try linkedCheckMessageId($0) }
            try linkedCheckWait("gone \(gone)") {
                try host.first(account.postbox.transaction { transaction in gone.allSatisfy { transaction.getMessage($0) == nil } })
            }
            let rows = step["awaitRows"] as? [[Any]] ?? []
            try linkedCheckWait("rows \(rows)") {
                try host.first(account.postbox.transaction { transaction in
                    rows.allSatisfy { value in
                        let namespace = value.count > 3 ? (try? linkedCheckNamespace(value[3])) ?? Namespaces.Message.Cloud : Namespaces.Message.Cloud
                        let id = MessageId(peerId: PeerId(value[0] as! Int64), namespace: namespace, id: value[1] as! Int32)
                        return transaction.getMessage(id).map { Int($0.stableVersion) >= value[2] as! Int } ?? false
                    }
                })
            }
            if let quiet = step["quiet"] as? Double {
                linkedCheckPause(quiet)
            }
            queue.sync {}
            var requests: LinkedCheckFields = [:]
            for method in methods {
                let payloads = engine.payloads(method)
                let start = seen[method] ?? 0
                if payloads.count > start {
                    requests[method] = payloads[start...].map { Array($0) }
                    seen[method] = payloads.count
                }
            }
            entry["requests"] = requests
            steps.append(entry)
        }
        queue.sync {
            contexts = nil
        }
        output["steps"] = steps
        if input["logged"] != nil {
            output["logged"] = logged.with { $0 }
        }
        if let combine = input["combine"] as? [[Any]] {
            output["combined"] = try combine.map { value -> Int64 in
                var accumulator = UInt64(bitPattern: try linkedCheckRequire(value[0] as? Int64))
                combineInt64Hash(&accumulator, with: try linkedCheckPeerId(value[1]))
                return finalizeInt64Hash(accumulator)
            }
        }
        let watch = try (input["watch"] as? [Int64] ?? []).map { try linkedCheckPeerId($0) }
        output["peers"] = try host.first(account.postbox.transaction { transaction in
            watch.map { peerId -> [LinkedCheckFields] in
                var rows: [(Int32, Int32, LinkedCheckFields)] = []
                transaction.withAllMessages(peerId: peerId, namespace: nil) { message in
                    rows.append((message.id.namespace, message.id.id, linkedCheckRow(message)))
                    return true
                }
                return rows.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
            }
        })
    }
    return output
}
#endif
