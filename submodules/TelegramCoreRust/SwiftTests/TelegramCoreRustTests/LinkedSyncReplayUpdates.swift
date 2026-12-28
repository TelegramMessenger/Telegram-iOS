#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

func observeLinkedSyncReplayUpdates(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try syncReplayRun(input, host: host)
}

func syncReplayRun(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    try host.withAccount { account, engine in
        let run = try SyncReplayRun(account: account, engine: engine, host: host)
        defer { run.close() }
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, try replies.map(syncReplayReply))
        }
        for step in input["steps"] as! [[String: Any]] {
            results.append(try run.perform(step))
        }
    }
    return results
}

private func syncReplayReply(_ value: Any) throws -> ScriptedEngine.Reply {
    if let hex = value as? String { return .value(syncReplayData(hex)) }
    let fields = value as! [String: Any]
    return .rpcError(Int32(fields["code"] as? Int ?? 400), fields["error"] as! String)
}

private func syncReplayData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

private func syncReplayApi<T>(_ value: Any?) throws -> T {
    let parsed = Api.parse(TelegramApi.Buffer(data: syncReplayData(value as! String)))
    guard let result = parsed as? T else { throw CocoaError(.fileReadCorruptFile) }
    return result
}

private let syncReplayNamespaces: [Int32] = [Namespaces.Peer.CloudUser._internalGetInt32Value(), Namespaces.Peer.CloudGroup._internalGetInt32Value(), Namespaces.Peer.CloudChannel._internalGetInt32Value(), Namespaces.Peer.SecretChat._internalGetInt32Value()]
private let syncReplayPrefixes = ["u", "g", "c", "s"]

private func syncReplayPeerId(_ value: Any?) -> PeerId {
    let parts = (value as! String).split(separator: ":")
    let id = PeerId.Id._internalFromInt64Value(Int64(parts[1])!)
    let namespace: PeerId.Namespace
    switch parts[0] {
    case "u": namespace = Namespaces.Peer.CloudUser
    case "g": namespace = Namespaces.Peer.CloudGroup
    case "c": namespace = Namespaces.Peer.CloudChannel
    default: namespace = Namespaces.Peer.SecretChat
    }
    return PeerId(namespace: namespace, id: id)
}

private func syncReplayName(_ peerId: PeerId) -> String {
    let index = syncReplayNamespaces.firstIndex(of: peerId.namespace._internalGetInt32Value())
    return "\(index.map { syncReplayPrefixes[$0] } ?? "?"):\(peerId.id._internalGetInt64Value())"
}

private func syncReplayMessageName(_ id: MessageId) -> String {
    "\(syncReplayName(id.peerId))/\(id.namespace)/\(id.id)"
}

private func syncReplayMessageId(_ value: Any?) -> MessageId {
    let parts = (value as! String).split(separator: "/")
    return MessageId(peerId: syncReplayPeerId(String(parts[0])), namespace: Int32(parts[1])!, id: Int32(parts[2])!)
}

private func syncReplayOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func syncReplayInt32(_ value: Any?) -> Int32 {
    Int32((value as! NSNumber).intValue)
}

private func syncReplayState(_ value: Any?) -> AuthorizedAccountState.State {
    let values = (value as! [NSNumber]).map { Int32($0.intValue) }
    return AuthorizedAccountState.State(pts: values[0], qts: values[1], date: values[2], seq: values[3])
}

private func syncReplayDifferencePolicy(_ value: Any?) -> DifferencePolicy {
    value as? String == "extension" ? .notificationExtension : .mainApp
}

private func syncReplayBody(_ value: Any) -> String {
    String(describing: value).replacingOccurrences(of: "TelegramCore.", with: "").replacingOccurrences(of: "Postbox.", with: "")
}

private func syncReplayAttribute(_ attribute: MessageAttribute) -> String {
    switch attribute {
    case let value as ChannelMessageStateVersionAttribute: return "pts:\(value.pts)"
    case let value as EditedMessageAttribute: return "edited:\(value.date):\(value.isHidden)"
    case let value as ViewCountMessageAttribute: return "views:\(value.count)"
    case let value as ForwardCountMessageAttribute: return "forwards:\(value.count)"
    case let value as ReplyMessageAttribute: return "reply:\(syncReplayMessageName(value.messageId))"
    case let value as TextEntitiesMessageAttribute: return "entities:" + value.entities.map { "\($0.range.lowerBound)-\($0.range.upperBound) \(syncReplayBody($0.type))" }.joined(separator: ",")
    case let value as ReactionsMessageAttribute:
        let reactions = value.reactions.map { reaction -> String in
            let name: String
            switch reaction.value {
            case let .builtin(text): name = text
            case let .custom(fileId): name = "custom\(fileId)"
            case .stars: name = "stars"
            }
            return "\(name)=\(reaction.count)" + (reaction.chosenOrder.map { "@\($0)" } ?? "")
        }.joined(separator: ",")
        return "reactions:\(reactions):unseen=\(value.hasUnseen)"
    case let value as AudioTranscriptionMessageAttribute: return "transcription:\(value.id):\(value.text):\(value.isPending)"
    case let value as ReplyThreadMessageAttribute: return "thread:\(value.count):\(value.maxMessageId ?? -1):\(value.maxReadMessageId ?? -1)"
    case let value as AuthSessionInfoAttribute: return "auth:\(value.hash):\(value.timestamp)"
    case let value as AutoclearTimeoutMessageAttribute: return "autoclear:\(value.timeout)"
    case let value as ConsumableContentMessageAttribute: return "consumable:\(value.consumed)"
    case let value as ConsumablePersonalMentionMessageAttribute: return "mention:consumed=\(value.consumed):pending=\(value.pending)"
    case let value as EphemeralReplacementMessageAttribute: return "replacement:\(value.state):\(syncReplayMessageName(value.replacementMessageId))"
    default: return String(describing: type(of: attribute))
    }
}

private func syncReplayExtended(_ media: TelegramExtendedMedia) -> String {
    switch media {
    case let .preview(dimensions, _, videoDuration):
        return "preview \(dimensions.map { "\($0.width)x\($0.height)" } ?? "-") \(videoDuration.map(String.init) ?? "-")"
    case let .full(media):
        return "full \(syncReplayMedia(media))"
    }
}

private func syncReplayMedia(_ media: Media) -> String {
    switch media {
    case let value as TelegramMediaAction: return "action:\(syncReplayBody(value.action))"
    case let value as TelegramMediaWebpage:
        let kind: String
        switch value.content {
        case .Pending: kind = "pending"
        case let .Loaded(content): kind = "loaded:\(content.url):\(content.title ?? "")"
        }
        return "webpage:\(value.webpageId.id):\(kind)"
    case let value as TelegramMediaPoll:
        let voters = value.results.voters?.map { "\($0.opaqueIdentifier.map { String($0) }.joined(separator: "."))=\($0.count.map(String.init) ?? "-")" }.joined(separator: ",") ?? "-"
        return "poll:\(value.pollId.id):\(value.text):closed=\(value.isClosed):total=\(value.results.totalVoters.map(String.init) ?? "-"):voters=\(voters):unseen=\(value.results.hasUnseenVotes.map { "\($0)" } ?? "-")"
    case let value as TelegramMediaInvoice:
        return "invoice:\(value.title):\(value.extendedMedia.map(syncReplayExtended) ?? "-")"
    case let value as TelegramMediaPaidContent:
        return "paid:\(value.amount):\(value.extendedMedia.map(syncReplayExtended).joined(separator: ","))"
    case let value as TelegramMediaWidget:
        return "widget:\(value.publicData.map { String(decoding: $0, as: UTF8.self) } ?? "-"):\(value.publicDataHash.map(String.init) ?? "-"):\(value.chatData.map { String(decoding: $0, as: UTF8.self) } ?? "-")"
    case let value as TelegramMediaFile: return "file:\(value.fileId.id)"
    case let value as TelegramMediaImage: return "image:\(value.imageId.id)"
    default: return String(describing: type(of: media))
    }
}

private func syncReplayMessage(_ message: Message) -> [String: Any] {
    var result: [String: Any] = ["id": "\(message.id.namespace)/\(message.id.id)", "date": message.timestamp, "flags": message.flags.rawValue, "text": message.text]
    if message.tags.rawValue != 0 { result["tags"] = message.tags.rawValue }
    if message.globalTags.rawValue != 0 { result["globalTags"] = message.globalTags.rawValue }
    if let author = message.author { result["author"] = syncReplayName(author.id) }
    if let thread = message.threadId { result["thread"] = thread }
    if !message.attributes.isEmpty { result["attrs"] = message.attributes.map(syncReplayAttribute) }
    if !message.media.isEmpty { result["media"] = message.media.map(syncReplayMedia) }
    return result
}

private func syncReplayThread(_ data: MessageHistoryThreadData) -> [String: Any] {
    ["title": data.info.title, "icon": syncReplayOptional(data.info.icon), "color": data.info.iconColor,
     "unread": data.incomingUnreadCount, "marked": data.isMarkedUnread, "maxIn": data.maxIncomingReadId,
     "maxKnown": data.maxKnownMessageId, "maxOut": data.maxOutgoingReadId, "closed": data.isClosed,
     "hidden": data.isHidden, "mute": syncReplayBody(data.notificationSettings.muteState), "feeRemoved": data.isMessageFeeRemoved,
     "owned": data.isOwnedByMe, "author": syncReplayName(data.author), "created": data.creationDate]
}

private func syncReplayDraft(_ draft: Api.DraftMessage) -> String {
    switch draft {
    case let .draftMessage(data): return "\(data.message) \(data.date)"
    case .draftMessageEmpty: return "empty"
    }
}

private func syncReplayEvents(_ replayed: AccountReplayedFinalState) -> [String: Any] {
    var result: [String: Any] = [:]
    func ids(_ key: String, _ values: [MessageId]) {
        if !values.isEmpty { result[key] = values.map(syncReplayMessageName).sorted() }
    }
    ids("added", replayed.addedIncomingMessageIds)
    ids("scheduledSent", replayed.wasScheduledMessageIds)
    ids("sentScheduled", Array(replayed.sentScheduledMessageIds))
    ids("reportDelivery", Array(replayed.reportMessageDelivery))
    ids("conference", replayed.addedConferenceInvitationMessagesIds)
    if !replayed.deletedMessageIds.isEmpty {
        result["deleted"] = replayed.deletedMessageIds.map { id -> String in
            switch id {
            case let .global(value): return "global:\(value)"
            case let .messageId(value): return syncReplayMessageName(value)
            }
        }
    }
    if !replayed.addedReactionEvents.isEmpty {
        result["reactionEvents"] = replayed.addedReactionEvents.map { "\(syncReplayName($0.reactionAuthor.id)) \(syncReplayBody($0.reaction)) \(syncReplayMessageName($0.message.id))" }
    }
    if !replayed.updatedTypingActivities.isEmpty {
        result["typing"] = replayed.updatedTypingActivities.flatMap { space, values in
            values.map { peerId, activity -> String in
                "\(syncReplayName(space.peerId)) \(syncReplayBody(space.category)) \(syncReplayName(peerId)) \(activity.map(syncReplayBody) ?? "none")"
            }
        }.sorted()
    }
    if !replayed.updatedWebpages.isEmpty {
        result["webpages"] = replayed.updatedWebpages.map { id, webpage -> String in "\(id.id) \(webpage.map(syncReplayMedia) ?? "removed")" }.sorted()
    }
    if !replayed.updatedCalls.isEmpty {
        result["calls"] = replayed.updatedCalls.map { call -> String in
            switch call {
            case let .phoneCallDiscarded(data): return "discarded \(data.id)"
            case let .phoneCallEmpty(data): return "empty \(data.id)"
            case let .phoneCallWaiting(data): return "waiting \(data.id)"
            case let .phoneCallRequested(data): return "requested \(data.id)"
            case let .phoneCallAccepted(data): return "accepted \(data.id)"
            case let .phoneCall(data): return "call \(data.id)"
            }
        }
    }
    if !replayed.addedCallSignalingData.isEmpty {
        result["signaling"] = replayed.addedCallSignalingData.map { "\($0.0) \($0.1.map { String($0) }.joined(separator: "."))" }
    }
    if !replayed.updatedGroupCallParticipants.isEmpty {
        result["groupCalls"] = replayed.updatedGroupCallParticipants.map { id, update -> String in
            switch update {
            case let .state(value): return "\(id) state version=\(value.version) count=\(value.participantUpdates.count) removal=\(value.removePendingMuteStates.count)"
            case let .call(isTerminated, muted, messages, title, recording, schedule, video, count, isMin):
                return "\(id) call terminated=\(isTerminated) muted=\(muted.isMuted)/\(muted.canChange) messages=\(messages.isEnabled)/\(messages.canChange)/\(syncReplayBody(messages.sendPaidMessagesStars)) title=\(title ?? "-") record=\(recording.map(String.init) ?? "-") schedule=\(schedule.map(String.init) ?? "-") video=\(video) count=\(count.map(String.init) ?? "-") min=\(isMin)"
            case let .conferenceChainBlocks(subChainId, blocks, nextOffset):
                return "\(id) blocks \(subChainId) \(blocks.map { $0.map { String($0) }.joined(separator: ".") }.joined(separator: "|")) \(nextOffset)"
            }
        }
    }
    if !replayed.groupCallMessageUpdates.isEmpty {
        result["groupCallMessages"] = replayed.groupCallMessageUpdates.map { value -> String in
            switch value.update {
            case let .newPlaintextMessage(authorId, isFromAdmin, messageId, text, entities, timestamp, stars):
                return "\(value.callId) plain \(syncReplayName(authorId)) admin=\(isFromAdmin) id=\(messageId) \(text) entities=\(entities.count) date=\(timestamp) stars=\(stars.map { "\($0)" } ?? "-")"
            case let .newOpaqueMessage(authorId, data):
                return "\(value.callId) opaque \(syncReplayName(authorId)) \(data.map { String($0) }.joined(separator: "."))"
            }
        }
    }
    if !replayed.storyUpdates.isEmpty {
        result["stories"] = replayed.storyUpdates.map { update -> String in
            switch update {
            case let .added(peerId, item): return "added \(syncReplayName(peerId)) \(item.id)"
            case let .deleted(peerId, id): return "deleted \(syncReplayName(peerId)) \(id)"
            case let .read(peerId, maxId): return "read \(syncReplayName(peerId)) \(maxId)"
            case let .updateMyReaction(peerId, id, reaction): return "reaction \(syncReplayName(peerId)) \(id) \(reaction.map(syncReplayBody) ?? "-")"
            default: return syncReplayBody(update)
            }
        }
    }
    if let value = replayed.delayNotificatonsUntil { result["delayUntil"] = value }
    func threads(_ key: String, _ values: [PeerAndBoundThreadId: MessageId.Id]) {
        if !values.isEmpty { result[key] = values.map { "\(syncReplayName($0.key.peerId)) \($0.key.threadId) \($0.value)" }.sorted() }
    }
    threads("threadReadIn", replayed.updatedIncomingThreadReadStates)
    threads("threadReadOut", replayed.updatedOutgoingThreadReadStates)
    if replayed.updateConfig { result["config"] = true }
    if replayed.isPremiumUpdated { result["premium"] = true }
    if !replayed.updatedStarsBalance.isEmpty { result["stars"] = replayed.updatedStarsBalance.map { "\(syncReplayName($0.key)) \($0.value.value).\($0.value.nanos)" }.sorted() }
    if !replayed.updatedTonBalance.isEmpty { result["ton"] = replayed.updatedTonBalance.map { "\(syncReplayName($0.key)) \($0.value.value).\($0.value.nanos)" }.sorted() }
    if !replayed.walletTransferUpdates.isEmpty { result["walletTransfers"] = replayed.walletTransferUpdates.map(syncReplayBody) }
    if !replayed.walletTonConnectEvents.isEmpty { result["tonConnect"] = replayed.walletTonConnectEvents.map(syncReplayBody) }
    if replayed.updatedWalletState != nil { result["walletState"] = true }
    if let value = replayed.updatedAgentSettings { result["agent"] = syncReplayBody(value) }
    if !replayed.updatedStarsRevenueStatus.isEmpty {
        result["revenue"] = replayed.updatedStarsRevenueStatus.map { "\(syncReplayName($0.key)) current=\($0.value.currentBalance.amount.value) available=\($0.value.availableBalance.amount.value) overall=\($0.value.overallRevenue.amount.value) withdraw=\($0.value.withdrawEnabled)" }.sorted()
    }
    if !replayed.updatedStarGiftAuctionState.isEmpty { result["auctions"] = replayed.updatedStarGiftAuctionState.keys.sorted() }
    if !replayed.updatedStarGiftAuctionMyState.isEmpty { result["myAuctions"] = replayed.updatedStarGiftAuctionMyState.map { "\($0.key) \($0.value.bidAmount.map { "\($0)" } ?? "-") \($0.value.acquiredCount)" }.sorted() }
    if let value = replayed.updatedEmojiGameInfo { result["emojiGame"] = syncReplayBody(value) }
    return result
}

final class SyncReplayRun {
    private let account: Account
    private let engine: ScriptedEngine
    private let host: OfflineAccountCase
    private let directory: URL
    private var manager: AccountManager<TelegramAccountManagerTypes>?
    private var resets: [String] = []
    private let removed = MessagesRemovedContext()
    private var previousWrites: ProvedHistoryWrites?

    init(account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws {
        self.account = account
        self.engine = engine
        self.host = host
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("sync-replay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    }

    func close() {
        if let previousWrites = self.previousWrites {
            ProvedHistoryWrites.set(previousWrites)
        }
        if let manager = self.manager {
            host.drainManager(manager)
        }
        self.manager = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func transaction<T>(_ body: @escaping (Transaction) throws -> T) throws -> T {
        try host.first(account.postbox.transaction { transaction -> Result<T, Error> in Result { try body(transaction) } }).get()
    }

    private func replay(_ finalState: AccountFinalState, policy: ReplayPolicy, delivered: [Int64: PeerId] = [:]) throws -> [String: Any] {
        let account = self.account
        let manager = self.manager!
        let events = try transaction { transaction -> [String: Any]? in
            replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: account.peerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: delivered, policy: policy).map(syncReplayEvents)
        }
        return events ?? ["rejected": true]
    }

    private func outcome(_ finalState: AccountFinalState, _ step: [String: Any]) throws -> [String: Any] {
        var flags: [String] = []
        if finalState.shouldPoll { flags.append("poll") }
        if finalState.incomplete { flags.append("incomplete") }
        if finalState.discard { flags.append("discard") }
        var result: [String: Any] = [:]
        if !flags.isEmpty { result["flags"] = flags }
        if !finalState.inlineChannelResets.isEmpty {
            result["inlineResets"] = finalState.inlineChannelResets.map { "\(syncReplayName($0.peerId)) \($0.pts.map(String.init) ?? "-")" }.sorted()
        }
        if finalState.discard {
            return result
        }
        if let interleaved = step["interleave"] as? [[String: Any]] {
            for item in interleaved { _ = try perform(item) }
        }
        let delivered = Dictionary(uniqueKeysWithValues: (step["delivered"] as? [[Any]] ?? []).map { (($0[0] as! NSNumber).int64Value, syncReplayPeerId($0[1])) })
        let policy: ReplayPolicy
        switch step["policy"] as? String {
        case "keepDate": policy = .verifiedKeepingStoredDate
        case "unverified": policy = .unverifiedChannelReset
        default: policy = .verified
        }
        result.merge(try replay(finalState, policy: policy, delivered: delivered), uniquingKeysWith: { lhs, _ in lhs })
        return result
    }

    private func resetHandler(_ step: [String: Any]) -> (([(peer: Peer, pts: Int32?)]) -> Void)? {
        guard step["asyncResets"] as? Bool == true else { return nil }
        return { peers in
            self.resets.append(contentsOf: peers.map { "\(syncReplayName($0.peer.id)) \($0.pts.map(String.init) ?? "-")" }.sorted())
        }
    }

    private func pushedGroups(_ step: [String: Any]) throws -> [UpdateGroup] {
        var groups: [UpdateGroup] = []
        let service = UpdateMessageService(peerId: account.peerId, ignoresShortSentMessages: false)
        let disposable = service.pipe.signal().start(next: { groups.append(contentsOf: $0) })
        defer { disposable.dispose() }
        for wire in step["wire"] as? [String] ?? [] {
            service.addUpdates(try syncReplayApi(wire) as Api.Updates)
        }
        for extra in step["groups"] as? [[String: Any]] ?? [] {
            switch extra["kind"] as! String {
            case "reset": groups.append(.reset(.none))
            case "channelPts": groups.append(.updateChannelPts(channelId: (extra["channel"] as! NSNumber).int64Value, pts: syncReplayInt32(extra["pts"]), ptsCount: syncReplayInt32(extra["count"])))
            case "pts": groups.append(.updatePts(pts: syncReplayInt32(extra["pts"]), ptsCount: syncReplayInt32(extra["count"])))
            case "ensure": groups.append(.ensurePeerHasLocalState(id: syncReplayPeerId(extra["peer"])))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        return groups
    }

    private func store(_ step: [String: Any]) throws {
        let accountPeerId = account.peerId
        let wires = step["wire"] as! [String]
        let messages = try wires.map { wire -> StoreMessage in
            let api: Api.Message = try syncReplayApi(wire)
            let namespace = step["namespace"].map { syncReplayInt32($0) } ?? Namespaces.Message.Cloud
            guard let message = StoreMessage(apiMessage: api, accountPeerId: accountPeerId, peerIsForum: step["forum"] as? Bool ?? false, namespace: namespace) else { throw CocoaError(.fileReadCorruptFile) }
            return message
        }
        let location: AddMessagesLocation = step["location"] as? String == "random" ? .Random : .UpperHistoryBlock
        try transaction { transaction in
            let _ = transaction.addMessages(messages, location: location)
        }
    }

    func perform(_ step: [String: Any]) throws -> Any {
        let accountPeerId = account.peerId
        switch step["op"] as! String {
        case "state":
            let value = step["value"].flatMap { $0 is NSNull ? nil : syncReplayState($0) }
            try transaction { transaction in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: value, invalidatedChannels: []))
            }
        case "peers":
            let chats: [Api.Chat] = try (step["chats"] as? [String] ?? []).map { try syncReplayApi($0) }
            let users: [Api.User] = try (step["users"] as? [String] ?? []).map { try syncReplayApi($0) }
            try transaction { transaction in
                updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
            }
        case "include":
            let peerIds = (step["peers"] as! [String]).map(syncReplayPeerId)
            let group = step["group"].map { syncReplayInt32($0) } ?? 0
            let minTimestamp = step["minTimestamp"].map { syncReplayInt32($0) }
            try transaction { transaction in
                for peerId in peerIds {
                    transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: group), pinningIndex: nil, minTimestamp: minTimestamp))
                    transaction.updateCurrentPeerNotificationSettings([peerId: TelegramPeerNotificationSettings.defaultSettings])
                }
            }
        case "notifySettings":
            let peerIds = (step["peers"] as! [String]).map(syncReplayPeerId)
            try transaction { transaction in
                for peerId in peerIds {
                    transaction.updateCurrentPeerNotificationSettings([peerId: TelegramPeerNotificationSettings.defaultSettings])
                }
            }
        case "botData":
            let peerId = syncReplayPeerId(step["peer"])
            let botId = syncReplayPeerId(step["bot"])
            let info = BotInfo(description: "Bot", photo: nil, video: nil, commands: [BotCommand(text: "old", description: "Old", isEphemeral: false)], menuButton: .commands, privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil)
            try transaction { transaction in
                let data: CachedPeerData
                if peerId.namespace == Namespaces.Peer.CloudUser {
                    data = CachedUserData().withUpdatedBotInfo(info)
                } else if peerId.namespace == Namespaces.Peer.CloudGroup {
                    data = CachedGroupData().withUpdatedBotInfos([CachedPeerBotInfo(peerId: botId, botInfo: info)])
                } else {
                    data = CachedChannelData().withUpdatedBotInfos([CachedPeerBotInfo(peerId: botId, botInfo: info)])
                }
                transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, _ in data })
            }
        case "secretChat":
            let peerId = syncReplayPeerId(step["peer"])
            let regular = syncReplayPeerId(step["regular"])
            try transaction { transaction in
                let chat = TelegramSecretChat(id: peerId, creationDate: 100, regularPeerId: regular, accessHash: 5, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
                updatePeersCustom(transaction: transaction, peers: [chat], update: { _, updated in updated })
                transaction.setPeerChatState(peerId, state: SecretChatState(role: .creator, embeddedState: .basicLayer, keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil))
            }
        case "filters":
            let filters = try (step["local"] as! [String]).map { ChatListFilter(apiFilter: try syncReplayApi($0)) }
            let remote = try (step["remote"] as? [String]).map { try $0.map { ChatListFilter(apiFilter: try syncReplayApi($0)) } }
            try transaction { transaction in
                let _ = updateChatListFiltersState(transaction: transaction, { state in
                    var state = state
                    state.filters = filters
                    state.remoteFilters = remote
                    return state
                })
            }
        case "messages":
            try store(step)
        case "channelState":
            let peerId = syncReplayPeerId(step["peer"])
            let pts = syncReplayInt32(step["pts"])
            try transaction { transaction in
                transaction.setPeerChatState(peerId, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
            }
        case "readState":
            let peerId = syncReplayPeerId(step["peer"])
            let values = (step["value"] as! [NSNumber]).map { Int32($0.intValue) }
            try transaction { transaction in
                transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: values[0], maxOutgoingReadId: values[1], maxKnownId: values[2], count: values[3], markedUnread: values[4] != 0)]])
            }
        case "thread":
            let peerId = syncReplayPeerId(step["peer"])
            let threadId = (step["thread"] as! NSNumber).int64Value
            let values = (step["value"] as! [NSNumber]).map { Int32($0.intValue) }
            try transaction { transaction in
                let data = MessageHistoryThreadData(creationDate: 100, isOwnedByMe: true, author: accountPeerId, info: EngineMessageHistoryThread.Info(title: "Seed", icon: nil, iconColor: 7), incomingUnreadCount: values[0], isMarkedUnread: false, maxIncomingReadId: values[1], maxKnownMessageId: values[2], maxOutgoingReadId: values[3], isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: peerId, threadId: threadId, info: StoredMessageHistoryThreadInfo(data)!)
            }
        case "slowMode":
            let peerId = syncReplayPeerId(step["peer"])
            let timeout = syncReplayInt32(step["timeout"])
            try transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [peerId], update: { _, current in
                    (current as? CachedChannelData ?? CachedChannelData()).withUpdatedSlowModeTimeout(timeout)
                })
            }
        case "counter":
            let peerId = syncReplayPeerId(step["peer"])
            let kinds: [String: MessageCounterKind] = ["mention": .mention, "reaction": .reaction, "pollVote": .pollVote]
            let kind = kinds[step["kind"] as! String]!
            let count = syncReplayInt32(step["count"])
            try transaction { transaction in
                transaction.resetMessageCounter(MessageCounterKey(peerId: peerId, threadId: nil, kind: kind), holeUpperBound: 0, count: count, confirmed: true, answerMessageIds: [])
            }
        case "pin":
            let group = PeerGroupId(rawValue: step["group"].map { syncReplayInt32($0) } ?? 0)
            let peerIds = (step["peers"] as! [String]).map(syncReplayPeerId)
            try transaction { transaction in
                transaction.setPinnedItemIds(groupId: group, itemIds: peerIds.map { .peer($0) })
            }
        case "pinThreads":
            let peerId = syncReplayPeerId(step["peer"])
            let threads = (step["threads"] as! [NSNumber]).map { $0.int64Value }
            try transaction { transaction in
                transaction.setPeerPinnedThreads(peerId: peerId, threadIds: threads)
            }
        case "push":
            let groups = try pushedGroups(step)
            guard let state = try host.first(initialStateWithUpdateGroups(postbox: account.postbox, groups: groups)) else { return ["noState": true] }
            let finalState = try host.first(finalStateWithUpdateGroups(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: state, groups: groups, asyncResetChannels: resetHandler(step)))
            return try outcome(finalState, step)
        case "difference":
            let difference: Api.updates.Difference = try syncReplayApi(step["wire"])
            guard let state = try host.first(initialStateWithDifference(postbox: account.postbox, difference: difference)) else { return ["noState": true] }
            let references: SyncReferencePolicy
            switch step["references"] as? String {
            case "once": references = .inlineOnce
            case "storeFirst": references = .storeFirst
            default: references = .inline
            }
            let tops: ChannelTooLongTopPolicy
            switch step["tops"] as? String {
            case "store": tops = .storeCarriedMessage(sentAt: FetchedAnswerAge.now() - (step["age"] as? Double ?? 0))
            case "none": tops = .none
            default: tops = .raiseChatListMinTimestamp
            }
            var finalState = try host.first(finalStateWithDifference(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: state, difference: difference, asyncResetChannels: resetHandler(step), references: references, tooLongChannelTops: tops))
            var extra: [String: Any] = [:]
            if step["recheck"] as? Bool == true {
                for item in step["interleave"] as? [[String: Any]] ?? [] { _ = try perform(item) }
                let sentAt = FetchedAnswerAge.now() - (step["recheckAge"] as? Double ?? 0)
                let current = finalState
                finalState = try transaction { finalStateRecheckingCarriedTops(transaction: $0, finalState: current, sentAt: sentAt) }
                extra["newTops"] = try transaction { [finalState] in newIncomingCarriedTops(transaction: $0, finalState: finalState).values.map(syncReplayMessageName).sorted() }
            }
            if !finalState.storedChannelTops.isEmpty {
                extra["carriedTops"] = finalState.storedChannelTops.values.map { "\(syncReplayMessageName($0.id)) \($0.timestamp)" }.sorted()
            }
            var next = step
            if step["recheck"] as? Bool == true { next["interleave"] = nil }
            return try outcome(finalState, next).merging(extra, uniquingKeysWith: { lhs, _ in lhs })
        case "poll":
            let peerId = syncReplayPeerId(step["peer"])
            guard let snapshot = try transaction({ channelPollInitialState($0, peerId: peerId) }) else { return ["noState": true] }
            let result = try host.first(pollChannel(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, peer: snapshot.0, state: snapshot.1))
            var kind = "applied"
            switch result {
            case .applied: break
            case .channelUnavailable: kind = "unavailable"
            case .noInputChannel: kind = "noInput"
            }
            var state = try host.first(resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: result.state))
            state = try host.first(resolveAssociatedStories(postbox: account.postbox, network: account.network, accountPeerId: accountPeerId, state: state))
            let resolved = try host.first(resolveMissingPeerChatInfos(accountPeerId: accountPeerId, network: account.network, state: state))
            var replayed = try outcome(AccountFinalState(state: resolved.0, shouldPoll: false, incomplete: false, discard: false), step)
            replayed["poll"] = kind
            if let timeout = result.timeout { replayed["timeout"] = timeout }
            return replayed
        case "pollOnce":
            let peerId = syncReplayPeerId(step["peer"])
            if step["standalone"] as? Bool == true {
                _ = try host.terminal(standalonePollChannelOnce(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, peerId: peerId, stateManager: account.stateManager))
                return NSNull()
            } else {
                var values: [Int32] = []
                var completed = false
                let disposable = pollChannelOnce(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, peerId: peerId, stateManager: account.stateManager, delayCompletion: step["delay"] as? Bool ?? false).start(next: { values.append($0) }, completed: { completed = true })
                defer { disposable.dispose() }
                let expected = step["values"].map { Int(syncReplayInt32($0)) }
                let deadline = Date().addingTimeInterval(25)
                while Date() < deadline && !completed && values.count < (expected ?? Int.max) {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                }
                if expected != nil {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                }
                return ["timeouts": values, "completed": completed] as [String: Any]
            }
        case "threads":
            let ids = (step["ids"] as! [[Any]]).map { PeerAndBoundThreadId(peerId: syncReplayPeerId($0[0]), threadId: ($0[1] as! NSNumber).int64Value) }
            let chats: [Api.Chat] = try (step["chats"] as? [String] ?? []).map { try syncReplayApi($0) }
            let users: [Api.User] = try (step["users"] as? [String] ?? []).map { try syncReplayApi($0) }
            let peers = try transaction { AccumulatedPeers(transaction: $0, chats: chats, users: users) }
            _ = try host.first(resolveForumThreads(accountPeerId: accountPeerId, postbox: account.postbox, source: .network(account.network), additionalPeers: peers, ids: ids))
        case "chatListThreads":
            return try chatListThreads(step)
        case "keepPolling":
            let count = Int(syncReplayInt32(step["count"]))
            var values: [Int32] = []
            let disposable = keepPollingChannel(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, peerId: syncReplayPeerId(step["peer"]), stateManager: account.stateManager).start(next: { value in
                DispatchQueue.main.async { values.append(value) }
            })
            defer { disposable.dispose() }
            let deadline = Date().addingTimeInterval(25)
            while Date() < deadline && values.count < count {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            return values
        case "answer":
            return try answer(step)
        case "request":
            let answer = try host.first(retryingDifferenceRequest(requestDifference(network: account.network, from: syncReplayState(step["from"]), ptsTotalLimit: step["limit"].map { syncReplayInt32($0) }, policy: syncReplayDifferencePolicy(step["policy"]))))
            guard let difference = answer else { return "authKeyDuplicated" }
            switch difference {
            case .difference: return "difference"
            case .differenceEmpty: return "empty"
            case .differenceSlice: return "slice"
            case .differenceTooLong: return "tooLong"
            }
        case "pollRead":
            let marker = (step["marker"] as! NSNumber).int64Value
            return try transaction { transaction -> [String: Any] in
                let read = MainAppPollRead(transaction: transaction, currentValidityMarker: marker)
                let channels: ([(peer: Peer, pts: Int32?)]) -> [String] = { $0.map { "\(syncReplayName($0.peer.id)) \($0.pts.map(String.init) ?? "-")" } }
                return ["pts": syncReplayOptional(read.state?.state?.pts), "disables": read.disablesParallelChannelReset,
                        "limit": syncReplayOptional(read.ptsTotalLimit), "invalidated": channels(read.invalidatedChannels), "recorded": channels(read.recordedChannels)]
            }
        case "appConfig":
            var values: [String: JSON] = [:]
            for (key, value) in step["data"] as! [String: Any] {
                if let text = value as? String {
                    values[key] = .string(text)
                } else {
                    values[key] = .number((value as! NSNumber).doubleValue)
                }
            }
            try transaction { transaction in
                updateAppConfiguration(transaction: transaction, { _ in AppConfiguration(data: .dictionary(values), hash: 0) })
            }
        case "debugLimit":
            let value = step["value"].flatMap { $0 is NSNull ? nil : syncReplayInt32($0) }
            try transaction { transaction in
                transaction.updatePreferencesEntry(key: PreferencesKeys.stateSyncDebugSettings, { _ in PreferencesEntry(StateSyncDebugSettings(ptsTotalLimitOverride: value)) })
            }
        case "invalidate":
            let channels = (step["channels"] as! [[Any]]).map { AuthorizedAccountState.InvalidatedChannel(peerId: syncReplayPeerId($0[0]), pts: $0[1] is NSNull ? nil : syncReplayInt32($0[1]), validityMarker: ($0[2] as! NSNumber).int64Value) }
            try transaction { transaction in
                transaction.setState((transaction.getState() as! AuthorizedAccountState).withInvalidatedChannels(channels))
            }
        case "record":
            let channels = (step["channels"] as! [[Any]]).map { (peerId: syncReplayPeerId($0[0]), pts: $0[1] is NSNull ? nil : syncReplayInt32($0[1])) }
            if step["ahead"] as? Bool == true {
                _ = try host.first(recordInlineChannelResetsAhead(postbox: account.postbox, channels: channels))
            } else {
                _ = try host.first(recordRefusedInlineChannelResets(postbox: account.postbox, channels: channels))
            }
        case "drop":
            let peerIds = (step["peers"] as! [String]).map(syncReplayPeerId)
            try transaction { transaction in
                dropInlineChannelResetRecords(transaction: transaction, peerIds: peerIds)
            }
        case "observe":
            return try (step["queries"] as! [[String: Any]]).map(observe)
        default:
            try configure(step)
        }
        return NSNull()
    }

    private func configure(_ step: [String: Any]) throws {
        switch step["op"] as! String {
        case "writes":
            if previousWrites == nil {
                previousWrites = ProvedHistoryWrites.current
            }
            ProvedHistoryWrites.set(step["value"] as? String == "lean" ? .lean : .swift)
        case "closeThreadRange":
            let peerId = syncReplayPeerId(step["peer"])
            let threadId = (step["thread"] as! NSNumber).int64Value
            let lower = syncReplayInt32(step["from"])
            try transaction { $0.closeHistoryRange(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: lower ... (Int32.max - 1)) }
        case "contacts":
            let peerIds = (step["peers"] as! [String]).map(syncReplayPeerId)
            try transaction { $0.replaceContactPeerIds(Set(peerIds)) }
        case "hiddenStories":
            let peerIds = (step["peers"] as! [String]).map(syncReplayPeerId)
            try transaction { $0.replaceAllStorySubscriptions(key: .hidden, state: nil, peerIds: peerIds) }
        case "localization":
            let code = step["code"] as! String
            let version = syncReplayInt32(step["version"])
            _ = try host.first(manager!.transaction { transaction -> Void in
                transaction.updateSharedData(SharedDataKeys.localizationSettings, { _ in
                    PreferencesEntry(LocalizationSettings(primaryComponent: LocalizationComponent(languageCode: code, localizedName: "Primary", localization: Localization(version: version, entries: [.string(key: "a", value: "old"), .string(key: "b", value: "kept")]), customPluralizationCode: nil), secondaryComponent: nil))
                })
            })
        case "themes":
            let themes = try (step["themes"] as! [String]).map { TelegramTheme(apiTheme: try syncReplayApi($0)) }
            let current = step["current"].map { themes[Int(syncReplayInt32($0))] }
            try transaction { transaction in
                let entries = themes.enumerated().map { index, theme -> OrderedItemListEntry in
                    var value = Int32(index)
                    return OrderedItemListEntry(id: MemoryBuffer(data: Data(bytes: &value, count: 4)), contents: CodableEntry(TelegramThemeNativeCodable(theme))!)
                }
                transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudThemes, items: entries)
            }
            _ = try host.first(manager!.transaction { transaction -> Void in
                transaction.updateSharedData(SharedDataKeys.themeSettings, { _ in PreferencesEntry(ThemeSettings(currentTheme: current)) })
            })
        default:
            throw CocoaError(.featureUnsupported)
        }
    }

    private func managerObserve(_ kind: String) throws -> Any? {
        switch kind {
        case "localization":
            return try host.first(manager!.transaction { transaction -> [String] in
                guard let settings = transaction.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self) else { return [] }
                let component = settings.primaryComponent
                return ["\(component.languageCode) \(component.localization.version)"] + component.localization.entries.map { entry -> String in
                    switch entry {
                    case let .string(key, value): return "\(key)=\(value)"
                    case let .pluralizedString(key, zero, one, two, few, many, other): return "\(key)=\([zero, one, two, few, many, other].map { $0 ?? "-" }.joined(separator: "|"))"
                    }
                }
            })
        case "currentTheme":
            return try host.first(manager!.transaction { transaction -> String in
                let theme = transaction.getSharedData(SharedDataKeys.themeSettings)?.get(ThemeSettings.self)?.currentTheme
                return theme.map { "\($0.id) \($0.title)" } ?? "-"
            })
        default:
            return nil
        }
    }

    private func answer(_ step: [String: Any]) throws -> Any {
        let account = self.account
        let difference: Api.updates.Difference? = try (step["wire"] as? String).map { try syncReplayApi($0) }
        let from: AuthorizedAccountState.State
        if let value = step["from"] {
            from = syncReplayState(value)
        } else {
            from = try transaction { ($0.getState() as! AuthorizedAccountState).state! }
        }
        let replayer = FinalStateReplayer(accountManager: manager!, postbox: account.postbox, accountPeerId: account.peerId, encryptionProvider: account.network.encryptionProvider, auxiliaryMethods: account.auxiliaryMethods, messagesRemovedContext: removed)
        let moveState = step["moveState"]
        let moveChannel = step["moveChannel"] as? [Any]
        let delivered = Dictionary(uniqueKeysWithValues: (step["delivered"] as? [[Any]] ?? []).map { (($0[0] as! NSNumber).int64Value, syncReplayPeerId($0[1])) })
        var reads = 0
        let outcome = try host.first(applyDifferenceAnswer(difference, requestedFrom: from, policy: syncReplayDifferencePolicy(step["policy"]), accountPeerId: account.peerId, postbox: account.postbox, network: account.network, queue: Queue.mainQueue(), replayer: replayer, asyncResetChannels: resetHandler(step), possiblyDeliveredMessagesUniqueIds: {
            reads += 1
            if moveState != nil || moveChannel != nil {
                let _ = account.postbox.transaction { transaction -> Void in
                    if let value = moveState {
                        let current = transaction.getState() as! AuthorizedAccountState
                        transaction.setState(current.changedState(syncReplayState(value)))
                    }
                    if let value = moveChannel {
                        transaction.setPeerChatState(syncReplayPeerId(value[0]), state: ChannelState(pts: syncReplayInt32(value[1]), invalidatedPts: nil, synchronizedUntilMessageId: nil))
                    }
                }.start()
            }
            return delivered
        }))
        var result: [String: Any] = ["reads": reads]
        switch outcome {
        case let .applied(replayed, isSlice):
            result["applied"] = syncReplayEvents(replayed)
            result["slice"] = isSlice
        case let .tooLong(replyPts): result["tooLong"] = replyPts
        case .authKeyDuplicated: result["outcome"] = "authKeyDuplicated"
        case .stateChangedMeanwhile: result["outcome"] = "stateChanged"
        case .replayRejected: result["outcome"] = "rejected"
        case .noInnerState: result["outcome"] = "noInnerState"
        }
        return result
    }

    private func chatListThreads(_ step: [String: Any]) throws -> Any {
        let accountPeerId = account.peerId
        let chats: [Api.Chat] = try (step["chats"] as? [String] ?? []).map { try syncReplayApi($0) }
        let users: [Api.User] = try (step["users"] as? [String] ?? []).map { try syncReplayApi($0) }
        let messages = try (step["wire"] as! [String]).map { wire -> StoreMessage in
            let api: Api.Message = try syncReplayApi(wire)
            guard let message = StoreMessage(apiMessage: api, accountPeerId: accountPeerId, peerIsForum: true) else { throw CocoaError(.fileReadCorruptFile) }
            return message
        }
        let topics: [Api.ForumTopic] = try (step["answered"] as? [String] ?? []).map { try syncReplayApi($0) }
        let peers = try transaction { AccumulatedPeers(transaction: $0, chats: chats, users: users) }
        var page = FetchedChatList(chatPeerIds: [], peers: peers, notificationSettings: [:], ttlPeriods: [:], viewForumAsMessages: [:], readStates: [:], mentionTagSummaries: [:], reactionTagSummaries: [:], pollVoteTagSummaries: [:], channelStates: [:], storeMessages: messages, topMessageIds: [:], lowerNonPinnedIndex: nil, pinnedItemIds: nil, folderSummaries: [:], peerGroupIds: [:], threadInfos: [:], inputStates: [])
        page.answerThreadInfos = threadDataOfFullForumTopics(topics)
        let resolved = try host.first(resolveForumThreads(accountPeerId: accountPeerId, postbox: account.postbox, source: .network(account.network), fetchedChatList: page))
        let thread: (PeerAndBoundThreadId) -> String = { "\(syncReplayName($0.peerId)) \($0.threadId)" }
        let infos = resolved.threadInfos.map { id, info -> String in
            let data = info.data
            return "\(thread(id)) \(data.info.title) unread=\(data.incomingUnreadCount) marked=\(data.isMarkedUnread) read=\(data.maxIncomingReadId)/\(data.maxOutgoingReadId)/\(data.maxKnownMessageId) top=\(info.topMessageId) counters=\(info.unreadMentionCount)/\(info.unreadReactionCount)/\(info.unreadPollVoteCount) free=\(data.isMessageFeeRemoved)"
        }.sorted()
        return [
            "infos": infos,
            "topMessages": resolved.topicTopMessages.map { message -> String in
                guard case let .Id(id) = message.id else { return "-" }
                return "\(syncReplayMessageName(id)) \(message.text)"
            }.sorted(),
            "drafts": resolved.threadInputStates.map { id, draft -> String in "\(thread(id)) \(syncReplayDraft(draft))" }.sorted()
        ] as [String: Any]
    }

    private func observe(_ query: [String: Any]) throws -> Any {
        let kind = query["kind"] as! String
        if let value = try managerObserve(kind) {
            return value
        }
        switch kind {
        case "payloads":
            return engine.payloads(query["method"] as! String).map { $0.map { String(format: "%02x", $0) }.joined() }
        case "resets":
            return resets
        case "resource":
            let mediaBox = account.postbox.mediaBox
            mediaBox.dataQueue.sync {}
            guard let path = mediaBox.completedResourcePath(id: MediaResourceId(query["id"] as! String)) else { return NSNull() }
            return try Data(contentsOf: URL(fileURLWithPath: path)).map { String(format: "%02x", $0) }.joined()
        case "invalidated":
            return try transaction { transaction -> [String] in
                (transaction.getState() as! AuthorizedAccountState).invalidatedChannels.map { "\(syncReplayName($0.peerId)) \($0.pts.map(String.init) ?? "-") \($0.validityMarker)" }
            }
        case "removed":
            let ids = (query["ids"] as! [Any]).map(syncReplayMessageId)
            return [removed.synchronouslyIsMessageDeletedInteractively(ids: ids).map(syncReplayMessageName), removed.synchronouslyIsMessageDeletedRemotely(ids: ids).map(syncReplayMessageName)]
        case "state":
            return try transaction { transaction -> Any in
                guard let state = (transaction.getState() as? AuthorizedAccountState)?.state else { return NSNull() }
                return [state.pts, state.qts, state.date, state.seq]
            }
        default:
            break
        }
        let peerId = query["peer"].map(syncReplayPeerId)
        let accountPeerId = account.peerId
        return try transaction { transaction -> Any in
            switch kind {
            case "messages":
                var messages: [Message] = []
                for namespace in 0 ..< Int32(16) {
                    transaction.withAllMessages(peerId: peerId!, namespace: namespace, { message in
                        messages.append(message)
                        return true
                    })
                }
                messages.sort { ($0.id.namespace, $0.id.id) < ($1.id.namespace, $1.id.id) }
                return messages.map(syncReplayMessage)
            case "readState":
                guard let states = transaction.getCombinedPeerReadState(peerId!) else { return NSNull() }
                return states.states.map { namespace, state -> [Any] in
                    switch state {
                    case let .idBased(maxIn, maxOut, maxKnown, count, marked):
                        return [namespace, maxIn, maxOut, maxKnown, count, marked]
                    case let .indexBased(maxIn, maxOut, count, marked):
                        return [namespace, "index", maxIn.timestamp, maxOut.timestamp, count, marked]
                    }
                }
            case "inclusion":
                switch transaction.getPeerChatListInclusion(peerId!) {
                case .notIncluded: return "none"
                case let .ifHasMessagesOrOneOf(groupId, pinningIndex, minTimestamp):
                    return [groupId.rawValue, syncReplayOptional(pinningIndex), syncReplayOptional(minTimestamp)]
                }
            case "channelState":
                guard let state = transaction.getPeerChatState(peerId!) as? ChannelState else { return NSNull() }
                return [state.pts, syncReplayOptional(state.invalidatedPts), syncReplayOptional(state.synchronizedUntilMessageId)]
            case "holes":
                return transaction.getHoles(peerId: peerId!, namespace: Namespaces.Message.Cloud).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
            case "notify":
                guard let settings = transaction.getPeerNotificationSettings(id: peerId!) as? TelegramPeerNotificationSettings else { return NSNull() }
                return syncReplayBody(settings.muteState) + " " + syncReplayBody(settings.messageSound)
            case "thread":
                guard let data = transaction.getMessageHistoryThreadInfo(peerId: peerId!, threadId: (query["thread"] as! NSNumber).int64Value)?.data.get(MessageHistoryThreadData.self) else { return NSNull() }
                return syncReplayThread(data)
            case "pinned":
                return transaction.getPinnedItemIds(groupId: PeerGroupId(rawValue: query["group"].map { syncReplayInt32($0) } ?? 0)).map { item -> String in
                    switch item {
                    case let .peer(peerId): return syncReplayName(peerId)
                    }
                }
            case "pinnedThreads":
                return transaction.getPeerPinnedThreads(peerId: peerId!)
            case "operations":
                return transaction.operationLogGetNextEntryLocalIndex(peerId: peerId ?? accountPeerId, tag: PeerOperationLogTag(value: Int(syncReplayInt32(query["tag"]))))
            default:
                return try SyncReplayRun.extraObserve(kind, query, transaction: transaction, accountPeerId: accountPeerId)
            }
        }
    }

    private static func extraObserve(_ kind: String, _ query: [String: Any], transaction: Transaction, accountPeerId: PeerId) throws -> Any {
        let peerId = query["peer"].map(syncReplayPeerId)
        switch kind {
        case "peer":
            guard let peer = transaction.getPeer(peerId!) else { return NSNull() }
            var result: [String: Any] = ["title": peer.debugDisplayTitle]
            if let user = peer as? TelegramUser {
                result["phone"] = syncReplayOptional(user.phone)
                result["usernames"] = user.usernames.map { "\($0.username):\($0.isActive)" }
                result["emoji"] = syncReplayOptional(user.emojiStatus.map { syncReplayBody($0.content) })
                result["premium"] = user.isPremium
            }
            if let group = peer as? TelegramGroup {
                result["banned"] = syncReplayOptional(group.defaultBannedRights.map { "\($0.flags.rawValue) \($0.untilDate)" })
                result["version"] = group.version
            }
            if let channel = peer as? TelegramChannel {
                result["banned"] = syncReplayOptional(channel.defaultBannedRights.map { "\($0.flags.rawValue) \($0.untilDate)" })
                result["participation"] = syncReplayBody(channel.participationStatus)
            }
            if let secret = peer as? TelegramSecretChat {
                result["state"] = syncReplayBody(secret.embeddedState)
            }
            return result
        case "presence":
            guard let presence = transaction.getPeerPresence(peerId: peerId!) as? TelegramUserPresence else { return NSNull() }
            return syncReplayBody(presence.status) + " activity=\(presence.lastActivity)"
        case "draft":
            let stored: StoredPeerChatInterfaceState?
            if let thread = query["thread"] as? NSNumber {
                stored = transaction.getPeerChatThreadInterfaceState(peerId!, threadId: thread.int64Value)
            } else {
                stored = transaction.getPeerChatInterfaceState(peerId!)
            }
            guard let data = stored?.data else { return NSNull() }
            let state = try AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data)
            return [syncReplayOptional(state.synchronizeableInputState.map { "\($0.text) \($0.timestamp)" }), syncReplayOptional(state.localDraftTimestamp)]
        case "composeStyle":
            guard let style = transaction.getPreferencesEntry(key: PreferencesKeys.aiComposeChatStyle(peerId: peerId!))?.get(AiComposeChatStyle.self) else { return NSNull() }
            return syncReplayBody(style)
        case "liveDraft":
            let location = PeerAndThreadId(peerId: peerId!, threadId: (query["thread"] as? NSNumber)?.int64Value)
            guard let draft = transaction.getCurrentTypingDraft(location: location) else { return NSNull() }
            return ["id": draft.id, "author": syncReplayName(draft.authorId), "text": draft.text, "date": draft.timestamp, "attrs": draft.attributes.map { attribute -> String in
                if let value = attribute as? TypingDraftMessageAttribute {
                    return "draft:\(value.randomId):stop=\(value.canStop):keep=\(value.keepOnStop):stopped=\(value.isStopped)"
                }
                return syncReplayAttribute(attribute)
            }]
        case "items":
            return transaction.getOrderedListItems(collectionId: syncReplayInt32(query["collection"])).map { entry -> String in
                entry.id.makeData().map { String(format: "%02x", $0) }.joined()
            }
        case "counters":
            return transaction.getMessageCounterKeys(peerId: peerId!).map { key -> String in
                let stats = transaction.getMessageCounterStats(key)
                return "\(key.threadId.map { "\($0)" } ?? "-") \(key.kind) count=\(stats?.count ?? -1) confirmed=\(stats?.confirmed ?? false)"
            }.sorted()
        default:
            return try SyncReplayRun.cachedObserve(kind, query, transaction: transaction)
        }
    }

    private static func cachedObserve(_ kind: String, _ query: [String: Any], transaction: Transaction) throws -> Any {
        let peerId = query["peer"].map(syncReplayPeerId)
        switch kind {
        case "cached":
            let data = transaction.getPeerCachedData(peerId: peerId!)
            if let user = data as? CachedUserData {
                return ["user": true, "blocked": user.isBlocked, "stories": user.flags.contains(.isBlockedFromStories), "theme": syncReplayOptional(user.chatTheme.map(syncReplayBody)), "wallpaper": syncReplayOptional(user.wallpaper.map(syncReplayBody)), "autoremove": syncReplayBody(user.autoremoveTimeout), "status": syncReplayOptional(user.peerStatusSettings.map { "\($0.flags.rawValue)" }), "flags": user.flags.rawValue, "commands": syncReplayOptional(user.botInfo?.commands.map { "\($0.text):\($0.description)" }), "menu": syncReplayOptional(user.botInfo.map { syncReplayBody($0.menuButton) })] as [String: Any]
            }
            if let group = data as? CachedGroupData {
                return ["group": true, "participants": syncReplayOptional(group.participants.map { participants -> [String] in
                    participants.participants.map { participant -> String in
                    switch participant {
                    case let .creator(id, rank): return "creator \(syncReplayName(id)) \(rank ?? "-")"
                    case let .member(id, invitedBy, invitedAt, rank): return "member \(syncReplayName(id)) \(syncReplayName(invitedBy)) \(invitedAt) \(rank ?? "-")"
                    case let .admin(id, invitedBy, invitedAt, rank): return "admin \(syncReplayName(id)) \(syncReplayName(invitedBy)) \(invitedAt) \(rank ?? "-")"
                    }
                }
                }), "version": syncReplayOptional(group.participants?.version), "status": syncReplayOptional(group.peerStatusSettings.map { "\($0.flags.rawValue)" }), "requests": syncReplayOptional(group.inviteRequestsPending), "autoremove": syncReplayBody(group.autoremoveTimeout), "theme": syncReplayOptional(group.chatTheme.map(syncReplayBody)), "bots": group.botInfos.map { "\(syncReplayName($0.peerId)) \($0.botInfo.commands.map { $0.text }.joined(separator: ","))" }, "call": syncReplayOptional(group.activeCall.map { "\($0.id) \($0.title ?? "-")" })] as [String: Any]
            }
            if let channel = data as? CachedChannelData {
                return ["channel": true, "status": syncReplayOptional(channel.peerStatusSettings.map { "\($0.flags.rawValue)" }), "requests": syncReplayOptional(channel.inviteRequestsPending), "autoremove": syncReplayBody(channel.autoremoveTimeout), "theme": syncReplayOptional(channel.chatTheme.map(syncReplayBody)), "bots": channel.botInfos.map { "\(syncReplayName($0.peerId)) \($0.botInfo.commands.map { $0.text }.joined(separator: ","))" }, "call": syncReplayOptional(channel.activeCall.map { "\($0.id) \($0.title ?? "-")" }), "minAvailable": syncReplayOptional(channel.minAvailableMessageId.map(syncReplayMessageName)), "migration": syncReplayOptional(channel.migrationReference.map { syncReplayMessageName($0.maxMessageId) }), "slowUntil": syncReplayOptional(channel.slowModeValidUntilTimestamp)] as [String: Any]
            }
            return syncReplayOptional(data.map { String(describing: type(of: $0)) })
        case "starsPrivacy":
            switch _internal_getStarsReactionDefaultPrivacy(transaction: transaction) {
            case .default: return "default"
            case .anonymous: return "anonymous"
            case let .peer(peerId): return syncReplayName(peerId)
            }
        case "filters":
            let state = _internal_currentChatListFiltersState(transaction: transaction)
            let names: ([ChatListFilter]) -> [String] = { filters in
                filters.map { filter in
                    if case let .filter(id, title, _, _) = filter { return "\(id) \(title.text)" }
                    return "all"
                }
            }
            return ["local": names(state.filters), "remote": syncReplayOptional(state.remoteFilters.map(names))] as [String: Any]
        case "pendingTopics":
            let items = transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self)?.items ?? []
            return items.map { "\(syncReplayName($0.id.peerId)) \($0.id.threadId) refresh=\($0.refresh)" }.sorted()
        case "story":
            let id = StoryId(peerId: peerId!, id: syncReplayInt32(query["id"]))
            guard let entry = transaction.getStory(id: id) else { return NSNull() }
            guard let item = entry.get(Stories.StoredItem.self) else { return "missing" }
            switch item {
            case let .item(value): return "item \(value.id) \(value.timestamp) \(value.expirationTimestamp) \(value.text) \(value.media.map(syncReplayMedia) ?? "-")"
            case let .placeholder(value): return "placeholder \(value.id)"
            }
        case "file":
            let id = MediaId(namespace: Namespaces.Media.CloudFile, id: (query["id"] as! NSNumber).int64Value)
            guard let file = transaction.getMedia(id) as? TelegramMediaFile else { return NSNull() }
            return "\(file.fileId.id) \(file.mimeType) \(file.size ?? -1)"
        case "packs":
            return transaction.getItemCollectionsInfos(namespace: syncReplayInt32(query["namespace"])).map { id, info -> String in
                let info = info as! StickerPackCollectionInfo
                let items = transaction.getItemCollectionItems(collectionId: id).map { item -> String in
                    let item = item as! StickerPackItem
                    let keys = item.indexKeys.map { String(decoding: $0.makeData(), as: UTF8.self) }.joined(separator: "+")
                    return "\(item.file.fileId.id):\(item.index.index):\(keys)"
                }
                return "\(id.id) \(info.title) count=\(info.count) [\(items.joined(separator: " "))]"
            }
        case "memberCount":
            return syncReplayOptional((transaction.getPeerCachedData(peerId: peerId!) as? CachedChannelData)?.participantsSummary.memberCount)
        case "threadHoles":
            return transaction.getThreadIndexHoles(peerId: peerId!, threadId: (query["thread"] as! NSNumber).int64Value, namespace: Namespaces.Message.Cloud).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
        case "anchor":
            return syncReplayOptional(transaction.getMessageHistoryAnchor(peerId: peerId!, namespace: Namespaces.Message.Cloud).map(syncReplayBody))
        case "themes":
            return transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudThemes).map { entry -> String in
                let theme = entry.contents.get(TelegramThemeNativeCodable.self)!.value
                return "\(theme.id) \(theme.title)"
            }
        case "preferences":
            let key = ValueBoxKey(length: 4)
            key.setInt32(0, value: syncReplayInt32(query["key"]))
            guard let entry = transaction.getPreferencesEntry(key: key) else { return NSNull() }
            switch query["type"] as! String {
            case "global":
                guard let value = entry.get(GlobalNotificationSettings.self) else { return NSNull() }
                return ["private": syncReplayBody(value.remote.privateChats), "groups": syncReplayBody(value.remote.groupChats), "channels": syncReplayBody(value.remote.channels)]
            default:
                guard let value = entry.get(AccountWebBrowserSettings.self) else { return NSNull() }
                return syncReplayBody(value)
            }
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
}
#endif
