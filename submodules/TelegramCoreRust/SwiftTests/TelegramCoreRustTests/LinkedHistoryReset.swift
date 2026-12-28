#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import TelegramApi

private typealias LinkedResetFields = [String: Any]

private func linkedResetRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedResetOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedResetPeerId(_ value: Any?) throws -> PeerId {
    PeerId(try linkedResetRequire(value as? Int64))
}

private func linkedResetState(_ values: [Int32]) -> AuthorizedAccountState.State {
    AuthorizedAccountState.State(pts: values[0], qts: values[1], date: values[2], seq: values[3])
}

private func linkedResetPeer(_ id: PeerId, forum: Bool, left: Bool) throws -> Peer {
    let raw = id.id._internalGetInt64Value()
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "Seed", lastName: nil, username: nil, phone: nil,
            photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Seed", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Seed", username: nil, photo: [], creationDate: 1,
            version: 1, participationStatus: left ? .left : .member, info: forum ? .group(.init(flags: [])) : .broadcast(.init(flags: [])),
            flags: forum ? [.isForum] : [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case Namespaces.Peer.SecretChat:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(41), accessHash: raw + 4000, role: .creator,
            embeddedState: .active, messageAutoremoveTimeout: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedResetSeed(_ input: LinkedResetFields, account: Account, host: OfflineAccountCase) throws {
    let forums = Set((input["forums"] as? [Int64] ?? []).map { PeerId($0) })
    let peers = try (input["peers"] as? [Int64] ?? []).map { raw in
        try linkedResetPeer(PeerId(raw), forum: forums.contains(PeerId(raw)), left: false)
    }
    let messages: [LinkedResetFields] = input["messages"] as? [LinkedResetFields] ?? []
    let records = try messages.map { fields -> StoreMessage in
        let peerId = try linkedResetPeerId(fields["peer"])
        let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: try linkedResetRequire(fields["id"] as? Int32))
        return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: fields["thread"] as? Int64,
            timestamp: try linkedResetRequire(fields["date"] as? Int32), flags: (fields["incoming"] as? Bool ?? false) ? [.Incoming] : [],
            tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId.namespace == Namespaces.Peer.SecretChat ? nil : peerId,
            text: "local \(id.id)", attributes: [], media: [])
    }
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        if input["record"] as? Bool ?? true {
            let state = (input["state"] as? [Int32]).map(linkedResetState)
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                state: state, invalidatedChannels: []))
        }
        updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        _ = transaction.addMessages(records, location: .UpperHistoryBlock)
        for fields in input["listed"] as? [LinkedResetFields] ?? [] {
            let peerId = try! linkedResetPeerId(fields["peer"])
            transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(
                groupId: PeerGroupId(rawValue: fields["group"] as? Int32 ?? 0),
                pinningIndex: (fields["pin"] as? Int).map { UInt16($0) }, minTimestamp: nil))
        }
        for fields in input["channelStates"] as? [[Any]] ?? [] {
            transaction.setPeerChatState(try! linkedResetPeerId(fields[0]), state: ChannelState(pts: fields[1] as! Int32,
                invalidatedPts: fields[2] as? Int32, synchronizedUntilMessageId: nil))
        }
        for fields in input["threads"] as? [[Any]] ?? [] {
            let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: PeerId(41),
                info: .init(title: fields[2] as! String, icon: nil, iconColor: 7), incomingUnreadCount: 3, isMarkedUnread: false,
                maxIncomingReadId: fields[3] as! Int32, maxKnownMessageId: fields[3] as! Int32, maxOutgoingReadId: 0, isClosed: false,
                isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
            transaction.setMessageHistoryThreadInfo(peerId: try! linkedResetPeerId(fields[0]), threadId: fields[1] as! Int64,
                info: StoredMessageHistoryThreadInfo(data)!)
        }
        for raw in input["filled"] as? [Int64] ?? [] {
            transaction.closeHistoryRange(peerId: PeerId(raw), threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere,
                range: 1 ... (Int32.max - 1))
        }
        let pinned = (input["pinned"] as? [Int64] ?? []).map { PinnedItemId.peer(PeerId($0)) }
        if !pinned.isEmpty {
            transaction.setPinnedItemIds(groupId: .root, itemIds: pinned)
        }
        for tag in input["tags"] as? [String] ?? [] {
            let buffer = ReactionsMessageAttribute.messageTag(reaction: .builtin(tag))
            transaction.replaceMessageTagSummary(peerId: account.peerId, threadId: nil, tagMask: [], namespace: Namespaces.Message.Cloud,
                customTag: buffer, count: 4, maxId: 9)
        }
        let deleted = (input["delete"] as? [[Any]] ?? []).map {
            MessageId(peerId: try! linkedResetPeerId($0[0]), namespace: Namespaces.Message.Cloud, id: $0[1] as! Int32)
        }
        if !deleted.isEmpty {
            _internal_deleteMessages(transaction: transaction, mediaBox: account.postbox.mediaBox, ids: deleted)
        }
        for fields in input["anchors"] as? [[Any]] ?? [] {
            setHistoryAnchor(transaction: transaction, peerId: try! linkedResetPeerId(fields[0]), anchor: .id(fields[1] as! Int32))
        }
        for fields in input["readStates"] as? [[Any]] ?? [] {
            let state = PeerReadState.idBased(maxIncomingReadId: fields[1] as! Int32, maxOutgoingReadId: fields[2] as! Int32,
                maxKnownId: fields[1] as! Int32, count: 0, markedUnread: false)
            transaction.resetIncomingReadStates([try! linkedResetPeerId(fields[0]): [Namespaces.Message.Cloud: state]])
        }
        for raw in input["push"] as? [Int64] ?? [] {
            transaction.setNeedsIncomingReadStatePush(PeerId(raw), thenSync: false)
        }
        return true
    })
}

private func linkedResetRanges(_ set: IndexSet) -> [[Int]] {
    set.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
}

private func linkedResetTimeout(_ value: CachedPeerAutoremoveTimeout) -> Any {
    switch value {
    case .unknown: return "unknown"
    case let .known(inner): return linkedResetOptional(inner?.peerValue)
    }
}

private func linkedResetCached(_ data: CachedPeerData?) -> Any {
    if let user = data as? CachedUserData {
        return ["type": "user", "ttl": linkedResetTimeout(user.autoremoveTimeout),
            "spam": linkedResetOptional(user.peerStatusSettings.map { $0.flags.contains(.spam) })] as LinkedResetFields
    } else if let group = data as? CachedGroupData {
        return ["type": "group", "ttl": linkedResetTimeout(group.autoremoveTimeout)] as LinkedResetFields
    } else if let channel = data as? CachedChannelData {
        let forum: Any
        switch channel.viewForumAsMessages {
        case .unknown: forum = "unknown"
        case let .known(value): forum = value
        }
        return ["type": "channel", "ttl": linkedResetTimeout(channel.autoremoveTimeout), "asMessages": forum] as LinkedResetFields
    }
    return NSNull()
}

private func linkedResetDraft(_ stored: StoredPeerChatInterfaceState?) -> Any {
    guard let data = stored?.data, let state = try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data) else {
        return NSNull()
    }
    return linkedResetOptional(state.synchronizeableInputState.map { [$0.text, $0.timestamp] as [Any] })
}

private func linkedResetSnapshot(_ peerId: PeerId, transaction: Transaction) -> LinkedResetFields {
    var result: LinkedResetFields = [:]
    var ids: [Int32] = []
    var texts: [String] = []
    transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud) { message in
        ids.append(message.id.id)
        texts.append(message.text)
        return true
    }
    result["ids"] = ids.sorted()
    result["holes"] = linkedResetRanges(transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud))
    result["anchor"] = linkedResetOptional(historyAnchorId(transaction: transaction, peerId: peerId))
    result["list"] = linkedResetOptional(transaction.getPeerChatListIndex(peerId).map { group, index in
        [group.rawValue, linkedResetOptional(index.pinningIndex), index.messageIndex.id.id, index.messageIndex.timestamp] as [Any]
    })
    if let state = transaction.getPeerChatState(peerId) as? ChannelState {
        result["channel"] = [state.pts, linkedResetOptional(state.invalidatedPts), linkedResetOptional(state.synchronizedUntilMessageId)] as [Any]
    }
    if let states = transaction.getPeerReadStates(peerId) {
        result["read"] = states.filter { $0.0 == Namespaces.Message.Cloud }.map { _, state -> [Any] in
            guard case let .idBased(incoming, outgoing, known, count, unread) = state else { return [] }
            return [incoming, outgoing, known, count, unread]
        }
    }
    if let operation = transaction.getIncomingReadStateSynchronizationOperation(peerId) {
        switch operation {
        case let .Push(_, thenSync): result["sync"] = thenSync ? "pushThenSync" : "push"
        case .Validate: result["sync"] = "validate"
        }
    }
    result["cached"] = linkedResetCached(transaction.getPeerCachedData(peerId: peerId))
    result["draft"] = linkedResetDraft(transaction.getPeerChatInterfaceState(peerId))
    result["notify"] = linkedResetOptional((transaction.getPeerNotificationSettings(id: peerId) as? TelegramPeerNotificationSettings).map {
        settings -> Any in
        switch settings.muteState {
        case .default: return "default"
        case .unmuted: return "unmuted"
        case let .muted(until): return until
        }
    })
    return result
}

private func linkedResetThread(_ peerId: PeerId, _ threadId: Int64, transaction: Transaction) -> Any {
    var result: LinkedResetFields = ["holes": linkedResetRanges(transaction.getThreadIndexHoles(peerId: peerId, threadId: threadId,
        namespace: Namespaces.Message.Cloud))]
    result["info"] = linkedResetOptional(transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data
        .get(MessageHistoryThreadData.self).map { [$0.info.title, $0.incomingUnreadCount, $0.maxIncomingReadId, $0.maxOutgoingReadId] as [Any] })
    result["draft"] = linkedResetDraft(transaction.getPeerChatThreadInterfaceState(peerId, threadId: threadId))
    return result
}

private func linkedResetObserve(_ input: LinkedResetFields, account: Account, host: OfflineAccountCase) throws -> LinkedResetFields {
    let watch = (input["watch"] as? [Int64] ?? []).map { PeerId($0) }
    let threads = (input["watchThreads"] as? [[Int64]] ?? []).map { (PeerId($0[0]), $0[1]) }
    let counts = try watch.map { peerId -> [Int32] in
        let value = try host.first(_internal_unseenMessageCounterCounts(postbox: account.postbox, peerId: peerId, threadId: nil))
        return [value.mentionCount, value.reactionCount, value.pollVoteCount]
    }
    return try host.first(account.postbox.transaction { transaction -> LinkedResetFields in
        var result: LinkedResetFields = ["counts": counts]
        let state = (transaction.getState() as? AuthorizedAccountState)?.state
        result["state"] = linkedResetOptional(state.map { [$0.pts, $0.qts, $0.date, $0.seq] })
        result["peers"] = watch.map { linkedResetSnapshot($0, transaction: transaction) }
        result["threads"] = threads.map { linkedResetThread($0.0, $0.1, transaction: transaction) }
        result["pinned"] = transaction.getPinnedItemIds(groupId: .root).map { item -> Int64 in
            switch item { case let .peer(peerId): return peerId.toInt64() }
        }
        result["listHoles"] = [PeerGroupId.root, .group(1)].map { group in
            transaction.allChatListHoles(groupId: group).map {
                [$0.index.id.peerId.toInt64(), Int64($0.index.id.id), Int64($0.index.timestamp)]
            }
        }
        result["pendingThreads"] = (transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?
            .get(PendingForumThreadInfos.self)?.items ?? []).map { [$0.peerId, $0.threadId, $0.refresh ? 1 : 0] }
        result["savedTags"] = transaction.getMessageTagSummaryCustomTags(peerId: account.peerId, threadId: nil, tagMask: [],
            namespace: Namespaces.Message.Cloud).map { tag -> [Int64] in
            let summary = transaction.getMessageTagSummary(peerId: account.peerId, threadId: nil, tagMask: [],
                namespace: Namespaces.Message.Cloud, customTag: tag)
            return [Int64(summary?.count ?? -1), Int64(summary?.range.maxId ?? -1)]
        }
        return result
    })
}

private func linkedResetIndex(_ value: Any?) throws -> MessageIndex {
    if value as? String == "upper" {
        return .absoluteUpperBound()
    }
    let fields = try linkedResetRequire(value as? [Int64])
    return MessageIndex(id: MessageId(peerId: PeerId(fields[0]), namespace: Namespaces.Message.Cloud, id: Int32(fields[1])),
        timestamp: Int32(fields[2]))
}

private func linkedResetCalls(account: Account, host: OfflineAccountCase) throws -> [[Any]] {
    let key = PostboxViewKey.globalMessageTags(globalTag: .Calls, position: .absoluteUpperBound(), count: 50, groupingPredicate: nil)
    let view = try host.first(account.postbox.combinedView(keys: [key]))
    let calls = try linkedResetRequire(view.views[key] as? GlobalMessageTagsView)
    return calls.entries.map { entry -> [Any] in
        switch entry {
        case let .message(message):
            return ["message", message.id.peerId.toInt64(), message.id.id, message.timestamp, message.globalTags.rawValue]
        case let .hole(index):
            return ["hole", index.id.peerId.toInt64(), index.id.id, index.timestamp]
        }
    }
}

private func linkedResetDuring(_ operations: [LinkedResetFields], account: Account, host: OfflineAccountCase) throws {
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        for fields in operations {
            if let move = fields["move"] as? [Int64] {
                _internal_updatePeerGroupIdInteractively(transaction: transaction, peerId: PeerId(move[0]),
                    groupId: PeerGroupId(rawValue: Int32(move[1])))
            }
            if let folder = fields["folder"] as? [Int64] {
                transaction.noteChatListFolderChange(PeerId(folder[0]))
                transaction.updatePeerChatListInclusion(PeerId(folder[0]), inclusion: .ifHasMessagesOrOneOf(
                    groupId: PeerGroupId(rawValue: Int32(folder[1])), pinningIndex: nil, minTimestamp: nil))
            }
            if let delete = fields["delete"] as? [Int64] {
                _internal_deleteMessages(transaction: transaction, mediaBox: account.postbox.mediaBox,
                    ids: [MessageId(peerId: PeerId(delete[0]), namespace: Namespaces.Message.Cloud, id: Int32(delete[1]))])
            }
        }
        return true
    })
}

private func linkedResetWait(_ condition: String, _ ready: () throws -> Bool) throws {
    let deadline = Date().addingTimeInterval(30)
    while try !ready() {
        if Date() >= deadline {
            throw NSError(domain: "history-reset: \(condition) not met", code: 0)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedResetAwaitMissing(_ input: LinkedResetFields, account: Account, host: OfflineAccountCase) throws {
    for fields in input["awaitMissing"] as? [[Any]] ?? [] {
        let id = MessageId(peerId: try linkedResetPeerId(fields[0]), namespace: Namespaces.Message.Cloud, id: fields[1] as! Int32)
        try linkedResetWait("message \(id.id) deleted") { try host.first(account.postbox.transaction({ $0.getMessage(id) == nil })) }
    }
}

func observeLinkedHistoryReset(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: LinkedResetFields = [:]
    let writes = input["writes"] as? String ?? "swift"
    ProvedHistoryWrites.set(writes == "lean" ? .lean : .swift)
    defer { ProvedHistoryWrites.set(.swift) }
    try host.withAccount { account, engine in
        try linkedResetSeed(input, account: account, host: host)
        let replies: [String: [Any]] = input["replies"] as? [String: [Any]] ?? [:]
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try linkedResetRequire(value as? [UInt8])))
            })
        }
        let followUps = DisposableSet()
        defer { followUps.dispose() }
        let previousDelay = FetchedAnswerAge.staleRestartDelay
        let previousMaximum = FetchedAnswerAge.maximum
        defer {
            FetchedAnswerAge.staleRestartDelay = previousDelay
            FetchedAnswerAge.maximum = previousMaximum
        }
        if let delays = input["staleDelays"] as? [Double] {
            FetchedAnswerAge.maximum = -1.0
            FetchedAnswerAge.staleRestartDelay = { attempt in
                if attempt >= delays.count { FetchedAnswerAge.maximum = previousMaximum }
                return delays[attempt - 1]
            }
        }
        var runs: [LinkedResetFields] = []
        for run in input["runs"] as? [LinkedResetFields] ?? [] {
            var wrote: [[Int64]] = []
            var registered: [[[Int64]]] = []
            let registers = run["register"] as? Bool ?? false
            var prefetched: (chats: FetchedChatList, fetchStartedAt: Double, pinnedWriteMark: Int64, folders: FirstLaunchFolders?)?
            if let batch = run["batch"] as? LinkedResetFields {
                let root: [UInt8] = try linkedResetRequire(batch["root"] as? [UInt8])
                let archive = batch["archive"] as? [UInt8]
                let page = fetchedFirstLaunchPage(root: try linkedResetDialogs(root), archive: try archive.map(linkedResetDialogs),
                    accountPeerId: account.peerId)
                let mark = try host.first(account.postbox.transaction { $0.pinnedItemsServerWriteMark() })
                let age = batch["age"] as? Double ?? 0
                prefetched = (page, FetchedAnswerAge.now() - age, mark, nil)
            }
            let reset = _internal_resetAccountState(postbox: account.postbox, network: account.network, accountPeerId: account.peerId,
                pts: run["pts"] as? Int32 ?? 0, keepsHigherStoredPts: run["keeps"] as? Bool ?? false,
                installing: (run["install"] as? [Int32]).map(linkedResetState), requiresInnerState: run["requires"] as? Bool ?? false,
                prefetched: prefetched,
                wroteChannels: { channels in wrote.append(channels.map { $0.toInt64() }.sorted()) },
                registerReferences: registers ? { _, messages in
                    registered.append(messages.compactMap { message -> [Int64]? in
                        guard case let .Id(id) = message.id else { return nil }
                        return [id.peerId.toInt64(), Int64(id.id)]
                    }.sorted { $0[0] != $1[0] ? $0[0] < $1[0] : $0[1] < $1[1] })
                } : nil,
                followUps: followUps)
            let signal: Signal<Never, NoError>
            if let hole = run["hole"] as? LinkedResetFields {
                let group = PeerGroupId(rawValue: try linkedResetRequire(hole["group"] as? Int32))
                signal = fetchChatListHole(postbox: account.postbox, network: account.network, accountPeerId: account.peerId,
                    groupId: group, hole: ChatListHole(index: try linkedResetIndex(hole["index"])))
            } else if let index = run["calls"] {
                signal = fetchCallListHole(network: account.network, postbox: account.postbox, accountPeerId: account.peerId,
                    holeIndex: try linkedResetIndex(index))
                |> ignoreValues
            } else {
                signal = reset
            }
            let completed: Any
            if let hold = run["hold"] as? LinkedResetFields {
                let method: String = try linkedResetRequire(hold["method"] as? String)
                let previous = engine.payloads(method).count
                let release = DispatchGroup()
                release.enter()
                engine.enqueue(method, [.after(release, delay: .milliseconds(0), Data(try linkedResetRequire(hold["reply"] as? [UInt8])))])
                let done = Atomic<Bool>(value: false)
                let disposable = signal.start(completed: { let _ = done.swap(true) })
                defer { disposable.dispose() }
                do {
                    try linkedResetWait("held \(method) sent") { engine.payloads(method).count > previous }
                    try linkedResetDuring(hold["during"] as? [LinkedResetFields] ?? [], account: account, host: host)
                } catch {
                    release.leave()
                    throw error
                }
                release.leave()
                try linkedResetWait("\(method) run completed") { done.with { $0 } }
                completed = done.with { $0 }
            } else {
                completed = try host.terminal(signal)
            }
            try linkedResetAwaitMissing(run, account: account, host: host)
            var observed = try linkedResetObserve(input, account: account, host: host)
            observed["completed"] = completed
            observed["wrote"] = wrote
            if input["watchCalls"] as? Bool == true { observed["calls"] = try linkedResetCalls(account: account, host: host) }
            if registers { observed["registered"] = registered }
            runs.append(observed)
        }
        output["runs"] = runs
        let methods = input["methods"] as? [String] ?? []
        output["requests"] = Dictionary(uniqueKeysWithValues: methods.map { method in (method, engine.payloads(method).map { Array($0) }) })
    }
    return output
}

private func linkedResetDialogs(_ bytes: [UInt8]) throws -> Api.messages.Dialogs {
    try linkedResetRequire(Api.parse(TelegramApi.Buffer(data: Data(bytes))) as? Api.messages.Dialogs)
}
#endif
