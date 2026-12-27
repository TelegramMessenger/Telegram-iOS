#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedMessageFacadeFields = [String: Any]

private func linkedMessageFacadeField<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedMessageFacadeOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedMessageFacadePeer(_ value: Any?) throws -> PeerId {
    let id: Int64 = try linkedMessageFacadeField(value)
    return PeerId(id)
}

private func linkedMessageFacadeId(_ fields: LinkedMessageFacadeFields) throws -> MessageId {
    try MessageId(peerId: linkedMessageFacadePeer(fields["peer"]), namespace: linkedMessageFacadeField(fields["namespace"]),
        id: linkedMessageFacadeField(fields["id"]))
}

private func linkedMessageFacadeIds(_ value: Any?) throws -> [MessageId] {
    let fields: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(value)
    return try fields.map(linkedMessageFacadeId)
}

private func linkedMessageFacadeIdValue(_ id: MessageId) -> [Any] {
    [id.peerId.toInt64(), id.namespace, id.id]
}

private func linkedMessageFacadeNow() -> Int32 {
    Int32(Date().timeIntervalSince1970)
}

private func linkedMessageFacadeChannel(_ fields: LinkedMessageFacadeFields) throws -> TelegramChannel {
    try TelegramChannel(id: linkedMessageFacadePeer(fields["peer"]), accessHash: .personal(linkedMessageFacadeField(fields["hash"])),
        title: linkedMessageFacadeField(fields["title"]), username: nil, photo: [], creationDate: linkedMessageFacadeField(fields["date"]),
        version: linkedMessageFacadeField(fields["version"]), participationStatus: .member, info: .broadcast(.init(flags: [])),
        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
        storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func linkedMessageFacadeDerived(_ value: Any?) throws -> [String: CodableEntry] {
    let bytes: [String: [UInt8]] = try linkedMessageFacadeField(value)
    return bytes.mapValues { CodableEntry(data: Data($0)) }
}

private func linkedMessageFacadeTranscriptionError(_ value: Any?) throws -> AudioTranscriptionMessageAttribute.TranscriptionError? {
    guard let raw = value as? Int32 else { return nil }
    guard let error = AudioTranscriptionMessageAttribute.TranscriptionError(rawValue: raw) else { throw CocoaError(.fileReadCorruptFile) }
    return error
}

private func linkedMessageFacadeCountdown(_ fields: LinkedMessageFacadeFields, base: Int32) -> Int32? {
    if let offset = fields["beginOffset"] as? Int32 { return base + offset }
    return fields["begin"] as? Int32
}

private func linkedMessageFacadeAttribute(_ fields: LinkedMessageFacadeFields, base: Int32) throws -> MessageAttribute {
    let kind: String = try linkedMessageFacadeField(fields["kind"])
    switch kind {
    case "consumable":
        return try ConsumableContentMessageAttribute(consumed: linkedMessageFacadeField(fields["consumed"]))
    case "mention":
        return try ConsumablePersonalMentionMessageAttribute(consumed: linkedMessageFacadeField(fields["consumed"]),
            pending: linkedMessageFacadeField(fields["pending"]))
    case "autoremove":
        return try AutoremoveTimeoutMessageAttribute(timeout: linkedMessageFacadeField(fields["timeout"]),
            countdownBeginTime: linkedMessageFacadeCountdown(fields, base: base))
    case "autoclear":
        return try AutoclearTimeoutMessageAttribute(timeout: linkedMessageFacadeField(fields["timeout"]),
            countdownBeginTime: linkedMessageFacadeCountdown(fields, base: base))
    case "transpose":
        return InvertMediaMessageAttribute()
    case "derived":
        return try DerivedDataMessageAttribute(data: linkedMessageFacadeDerived(fields["data"]))
    case "transcription":
        return try AudioTranscriptionMessageAttribute(id: linkedMessageFacadeField(fields["id"]),
            text: linkedMessageFacadeField(fields["text"]), isPending: linkedMessageFacadeField(fields["pending"]),
            didRate: linkedMessageFacadeField(fields["rated"]), error: linkedMessageFacadeTranscriptionError(fields["error"]))
    case "rich":
        let paragraphs: [String] = try linkedMessageFacadeField(fields["paragraphs"])
        let page = try InstantPage(blocks: paragraphs.map { .paragraph(.plain($0)) }, media: [:],
            isComplete: linkedMessageFacadeField(fields["complete"]), rtl: false, url: "", views: nil)
        return RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedMessageFacadeImage(_ fields: LinkedMessageFacadeFields) throws -> TelegramMediaImage {
    let id: Int64 = try linkedMessageFacadeField(fields["id"])
    let namespace: Int32 = try linkedMessageFacadeField(fields["namespace"])
    let representations: [TelegramMediaImageRepresentation]
    if let resourceId = fields["resource"] as? Int64 {
        let dimensions = try PixelDimensions(width: linkedMessageFacadeField(fields["width"]), height: linkedMessageFacadeField(fields["height"]))
        representations = [TelegramMediaImageRepresentation(dimensions: dimensions,
            resource: LocalFileMediaResource(fileId: resourceId), progressiveSizes: [], immediateThumbnailData: nil)]
    } else {
        representations = []
    }
    return TelegramMediaImage(imageId: MediaId(namespace: namespace, id: id), representations: representations,
        immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func linkedMessageFacadeMedia(_ fields: LinkedMessageFacadeFields) throws -> Media {
    let kind: String = try linkedMessageFacadeField(fields["kind"])
    switch kind {
    case "map":
        return try TelegramMediaMap(latitude: linkedMessageFacadeField(fields["latitude"]), longitude: linkedMessageFacadeField(fields["longitude"]),
            heading: fields["heading"] as? Int32, accuracyRadius: fields["radius"] as? Double, venue: nil,
            liveBroadcastingTimeout: fields["timeout"] as? Int32, liveProximityNotificationRadius: fields["proximity"] as? Int32)
    case "image":
        return try linkedMessageFacadeImage(fields)
    case "paid":
        let entries: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(fields["media"])
        return try TelegramMediaPaidContent(amount: linkedMessageFacadeField(fields["amount"]),
            extendedMedia: entries.map { try .full(media: linkedMessageFacadeMedia($0)) })
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedMessageFacadeStore(_ fields: LinkedMessageFacadeFields, base: Int32) throws -> StoreMessage {
    let attributes: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(fields["attributes"])
    let media: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(fields["media"])
    let date: Int32
    if let offset = fields["dateOffset"] as? Int32 { date = base + offset }
    else { date = try linkedMessageFacadeField(fields["date"]) }
    let forward = try (fields["forward"] as? LinkedMessageFacadeFields).map {
        try StoreMessageForwardInfo(authorId: linkedMessageFacadePeer($0["author"]), sourceId: nil, sourceMessageId: nil,
            date: linkedMessageFacadeField($0["date"]), authorSignature: nil, psaType: nil, flags: [])
    }
    return try StoreMessage(id: linkedMessageFacadeId(fields), customStableId: nil, globallyUniqueId: nil,
        groupingKey: nil, threadId: fields["thread"] as? Int64, timestamp: date,
        flags: StoreMessageFlags(rawValue: linkedMessageFacadeField(fields["flags"])),
        tags: MessageTags(rawValue: linkedMessageFacadeField(fields["tags"])), globalTags: [],
        localTags: LocalMessageTags(rawValue: linkedMessageFacadeField(fields["localTags"])),
        forwardInfo: forward, authorId: linkedMessageFacadePeer(fields["author"]), text: linkedMessageFacadeField(fields["text"]),
        attributes: attributes.map { try linkedMessageFacadeAttribute($0, base: base) }, media: media.map(linkedMessageFacadeMedia))
}

private func linkedMessageFacadeRich(_ rich: RichTextMessageAttribute) -> LinkedMessageFacadeFields {
    func page(_ value: InstantPage) -> LinkedMessageFacadeFields {
        let blocks = value.blocks.map { block -> [String] in
            if case let .paragraph(text) = block, case let .plain(value) = text { return ["paragraph", value] }
            return ["other"]
        }
        return ["blocks": blocks, "complete": value.isComplete]
    }
    return ["preview": page(rich.instantPage), "full": linkedMessageFacadeOptional(rich.fullInstantPage.map(page))]
}

private func linkedMessageFacadeRow(_ value: Message, view: String) -> Any {
    switch view {
    case "maps":
        return ["date": value.timestamp, "maps": value.media.compactMap { media -> [Any]? in
            guard let map = media as? TelegramMediaMap else { return nil }
            return [map.latitude.bitPattern.description, map.longitude.bitPattern.description,
                linkedMessageFacadeOptional(map.heading), linkedMessageFacadeOptional(map.accuracyRadius?.bitPattern.description),
                linkedMessageFacadeOptional(map.liveBroadcastingTimeout), linkedMessageFacadeOptional(map.liveProximityNotificationRadius)]
        }] as LinkedMessageFacadeFields
    case "consumption":
        let content = value.attributes.compactMap { $0 as? ConsumableContentMessageAttribute }.first
        let mention = value.attributes.compactMap { $0 as? ConsumablePersonalMentionMessageAttribute }.first
        let remove = value.attributes.compactMap { $0 as? AutoremoveTimeoutMessageAttribute }.first
        let clear = value.attributes.compactMap { $0 as? AutoclearTimeoutMessageAttribute }.first
        return ["content": linkedMessageFacadeOptional(content?.consumed),
            "mention": linkedMessageFacadeOptional(mention.map { [$0.consumed, $0.pending] }),
            "remove": linkedMessageFacadeOptional(remove.map { [$0.timeout, linkedMessageFacadeOptional($0.countdownBeginTime)] as [Any] }),
            "clear": linkedMessageFacadeOptional(clear.map { [$0.timeout, linkedMessageFacadeOptional($0.countdownBeginTime)] as [Any] })] as LinkedMessageFacadeFields
    case "rich":
        return ["rich": linkedMessageFacadeOptional(value.attributes.compactMap { $0 as? RichTextMessageAttribute }.first.map(linkedMessageFacadeRich)),
            "date": value.timestamp, "text": value.text, "invert": value.invertMedia] as LinkedMessageFacadeFields
    case "version":
        return value.stableVersion
    case "derived":
        return ["data": (value.derivedDataAttribute?.data ?? [:]).mapValues { Array($0.data) },
            "transcription": value.attributes.compactMap { $0 as? AudioTranscriptionMessageAttribute }.map {
                [$0.id, $0.text, $0.isPending, $0.didRate, linkedMessageFacadeOptional($0.error?.rawValue)] as [Any]
            }, "invert": value.invertMedia, "tags": value.tags.rawValue, "date": value.timestamp, "text": value.text] as LinkedMessageFacadeFields
    default: return value.text
    }
}

private func linkedMessageFacadeStory(_ fields: LinkedMessageFacadeFields) throws -> StoryItemsTableEntry {
    let id: Int32 = try linkedMessageFacadeField(fields["id"])
    let timestamp: Int32 = try linkedMessageFacadeField(fields["date"])
    let expiration: Int32 = try linkedMessageFacadeField(fields["expires"])
    let media = try linkedMessageFacadeImage(linkedMessageFacadeField(fields["image"]))
    let story = try EngineStoryItem(id: id, timestamp: timestamp, expirationTimestamp: expiration, media: .image(media),
        alternativeMediaList: [], mediaAreas: [], text: linkedMessageFacadeField(fields["text"]), entities: [], views: nil,
        privacy: nil, isPinned: false, isExpired: false, isPublic: false, isPending: false, isCloseFriends: false,
        isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false,
        isMy: linkedMessageFacadeField(fields["mine"]), myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: [])
    guard let entry = CodableEntry(Stories.StoredItem.item(story.asStoryItem())) else { throw CocoaError(.fileWriteUnknown) }
    return StoryItemsTableEntry(value: entry, id: id, expirationTimestamp: expiration, isCloseFriends: false, isLiveStream: false)
}

private func linkedMessageFacadeLoad(_ signal: Signal<GetMessagesResult, GetMessagesError>, host: OfflineAccountCase) throws -> LinkedMessageFacadeFields {
    let values = Atomic<[Any]>(value: [])
    let failure = Atomic<String?>(value: nil)
    let completed = try host.terminal(signal |> beforeNext { result in
        let value: [Any]
        switch result {
        case .progress: value = ["progress"]
        case let .result(messages): value = ["result", messages.map { [linkedMessageFacadeIdValue($0.id), $0.text] as [Any] }]
        }
        _ = values.modify { $0 + [value] }
    } |> mapError { error -> GetMessagesError in
        _ = failure.swap(String(describing: error))
        return error
    })
    return ["completed": completed, "events": values.with { $0 }, "error": linkedMessageFacadeOptional(failure.with { $0 })]
}

private func linkedMessageFacadeAction(_ fields: LinkedMessageFacadeFields, account: Account, host: OfflineAccountCase,
    base: Int32, saved: inout [String: Message]) throws -> Any {
    let messages = TelegramEngine(account: account).messages
    let op: String = try linkedMessageFacadeField(fields["op"])
    func id() throws -> MessageId { try linkedMessageFacadeId(fields) }
    func peer() throws -> PeerId { try linkedMessageFacadePeer(fields["peer"]) }
    switch op {
    case "clock":
        return linkedMessageFacadeNow()
    case "seedUsers":
        try host.seedUsers(linkedMessageFacadeField(fields["ids"]), in: account)
        return true
    case "clearDrafts":
        return try host.terminal(messages.clearCloudDraftsInteractively())
    case "drafts":
        let peers: [Int64] = try linkedMessageFacadeField(fields["peers"])
        let drafts = try host.first(account.postbox.transaction { tx in
            peers.map { tx.getPeerChatInterfaceState(PeerId($0))?.data }
        })
        return try drafts.map { data -> Any in
            guard let data else { return NSNull() }
            let state = try AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data)
            return linkedMessageFacadeOptional(state.synchronizeableInputState.map { [$0.text, $0.timestamp] as [Any] })
        }
    case "consume":
        return try host.terminal(messages.markMessageContentAsConsumedInteractively(messageId: id()))
    case "receipts":
        let id = try id()
        return try host.first(account.postbox.transaction { tx -> LinkedMessageFacadeFields in
            var operations: [[[Any]]] = []
            tx.operationLogEnumerateEntries(peerId: id.peerId, tag: OperationLogTags.SynchronizeConsumeMessageContents) { entry in
                if let operation = entry.contents as? SynchronizeConsumeMessageContentsOperation {
                    operations.append(operation.messageIds.map(linkedMessageFacadeIdValue))
                }
                return true
            }
            return ["operations": operations,
                "pending": tx.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id) is ConsumePersonalMessageAction]
        })
    case "deleteAuthor":
        return try host.terminal(messages.deleteAllMessagesWithAuthor(peerId: peer(),
            authorId: linkedMessageFacadePeer(fields["author"]), namespace: linkedMessageFacadeField(fields["namespace"])))
    case "deleteForwardAuthor":
        return try host.terminal(messages.deleteAllMessagesWithForwardAuthor(peerId: peer(),
            forwardAuthorId: linkedMessageFacadePeer(fields["author"]), namespace: linkedMessageFacadeField(fields["namespace"])))
    case "delete":
        let ids = try linkedMessageFacadeIds(fields["ids"])
        return try host.terminal(account.postbox.transaction { tx in messages.deleteMessages(transaction: tx, ids: ids) })
    case "deleteInteractive":
        let ids = try linkedMessageFacadeIds(fields["ids"])
        let raw: Int32 = try linkedMessageFacadeField(fields["type"])
        guard let type = InteractiveMessagesDeletionType(rawValue: raw) else { throw CocoaError(.fileReadCorruptFile) }
        return try host.terminal(messages.deleteMessagesInteractively(messageIds: ids, type: type))
    case "deletionState":
        let ids = try linkedMessageFacadeIds(fields["ids"])
        return ["interactive": messages.synchronouslyIsMessageDeletedInteractively(ids: ids).map(linkedMessageFacadeIdValue),
            "remote": messages.synchronouslyIsMessageDeletedRemotely(ids: ids).map(linkedMessageFacadeIdValue)]
    case "storedIds":
        let ids = try linkedMessageFacadeIds(fields["ids"])
        return try host.first(account.postbox.transaction { tx in
            ids.compactMap(tx.getMessage).map { linkedMessageFacadeIdValue($0.id) }
        })
    case "load":
        let ids = try linkedMessageFacadeIds(fields["ids"])
        let name: String = try linkedMessageFacadeField(fields["strategy"])
        let strategy: GetMessagesStrategy
        switch name {
        case "local": strategy = .local
        case "cloud": strategy = try .cloud(skipLocal: linkedMessageFacadeField(fields["skipLocal"]))
        default: throw CocoaError(.featureUnsupported)
        }
        return try linkedMessageFacadeLoad(messages.getMessagesLoadIfNecessary(ids, strategy: strategy), host: host)
    case "author":
        let value = try host.first(messages.requestMessageAuthor(id: id()))
        return linkedMessageFacadeOptional(value?.id.toInt64())
    case "user":
        let peer = try peer()
        let user = try host.first(account.postbox.transaction { $0.getPeer(peer) as? TelegramUser })
        guard let user else { return NSNull() }
        let personal: Int64?
        if case let .personal(value)? = user.accessHash { personal = value }
        else { personal = nil }
        return ["name": linkedMessageFacadeOptional(user.firstName), "personalHash": linkedMessageFacadeOptional(personal)]
    case "activeLocations":
        return try host.first(messages.activeLiveLocationMessages()).map { linkedMessageFacadeIdValue($0.id) }
    case "cancelLocation":
        return try host.terminal(messages.requestCancelLiveLocation(ids: linkedMessageFacadeIds(fields["ids"])))
    case "resources":
        return try host.first(messages.unsentAndFailedMessageResources()).map { $0.id.stringRepresentation }.sorted()
    case "readMetrics":
        let metrics: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(fields["metrics"])
        let parsed = try metrics.map { metric in
            try TelegramMessageReadMetric(id: linkedMessageFacadeField(metric["metric"]), messageId: linkedMessageFacadeId(metric),
                timeInViewMs: linkedMessageFacadeField(metric["time"]), activeTimeInViewMs: linkedMessageFacadeField(metric["active"]),
                heightToViewportRatio: linkedMessageFacadeField(metric["height"]), seenRangeRatio: linkedMessageFacadeField(metric["seen"]),
                eventTime: metric["eventTime"] as? Int32)
        }
        let via = try (fields["via"] as? LinkedMessageFacadeFields).map(linkedMessageFacadeId)
        return try host.terminal(messages.reportPeerReadMetrics(peerId: peer(), via: via, metrics: parsed))
    case "suggested":
        let kind: String = try linkedMessageFacadeField(fields["kind"])
        let action: TelegramEngine.Messages.MonoforumSuggestedPostAction
        switch kind {
        case "approve": action = .approve(timestamp: fields["date"] as? Int32)
        case "reject": action = .reject(comment: fields["comment"] as? String)
        default: throw CocoaError(.featureUnsupported)
        }
        return try host.terminal(messages.monoforumPerformSuggestedPostAction(id: id(), action: action))
    case "button":
        let button = try host.first(messages.requestMiniAppButton(peerId: peer(), requestId: linkedMessageFacadeField(fields["request"])))
        guard let button else { return NSNull() }
        let action: [Any]
        switch button.action {
        case let .openWebView(url, simple): action = ["webView", url, simple]
        default: action = [String(describing: button.action)]
        }
        return [button.title, action] as [Any]
    case "rich":
        let value = try host.first(messages.requestFullRichText(id: id()))
        return linkedMessageFacadeOptional(value.map(linkedMessageFacadeRich))
    case "remember":
        let key: String = try linkedMessageFacadeField(fields["key"])
        let id = try id()
        let value = try host.first(account.postbox.transaction { $0.getMessage(id) })
        saved[key] = value
        return linkedMessageFacadeOptional(value?.stableVersion)
    case "prepareRich":
        let keys: [String] = try linkedMessageFacadeField(fields["keys"])
        let values: [Message] = try keys.map { try linkedMessageFacadeField(saved[$0]) }
        return try host.terminal(messages.prepareScheduledRichText(values))
    case "replace":
        let value = try linkedMessageFacadeStore(fields, base: base)
        let id = try id()
        return try host.terminal(account.postbox.transaction { tx in tx.updateMessage(id, update: { _ in .update(value) }) })
    case "row":
        let view: String = try linkedMessageFacadeField(fields["view"])
        let id = try id()
        return try host.first(account.postbox.transaction { tx in
            linkedMessageFacadeOptional(tx.getMessage(id).map { linkedMessageFacadeRow($0, view: view) })
        })
    case "derivedKey":
        let key: String = try linkedMessageFacadeField(fields["key"])
        let data = (fields["data"] as? [UInt8]).map { CodableEntry(data: Data($0)) }
        return try host.terminal(messages.storeLocallyDerivedData(messageId: id(), key: key, value: data))
    case "derivedReplace":
        return try host.terminal(messages.storeLocallyDerivedData(messageId: id(), data: linkedMessageFacadeDerived(fields["data"])))
    case "derivedUpdate":
        let replacement = try linkedMessageFacadeDerived(fields["data"])
        let previous = Atomic<[String: [UInt8]]?>(value: nil)
        let complete = try host.terminal(messages.updateLocallyDerivedData(messageId: id(), update: { data in
            _ = previous.swap(data.mapValues { Array($0.data) })
            return replacement
        }))
        return ["completed": complete, "previous": linkedMessageFacadeOptional(previous.with { $0 })] as LinkedMessageFacadeFields
    case "transcribe":
        return try host.terminal(messages.storeLocallyTranscribedAudio(messageId: id(), text: linkedMessageFacadeField(fields["text"]),
            isFinal: linkedMessageFacadeField(fields["final"]), error: linkedMessageFacadeTranscriptionError(fields["error"])))
    case "cleanup":
        return try host.first(messages.deleteLocallyMadeTranscriptions(derivedKeys: linkedMessageFacadeField(fields["keys"])))
    case "storySubscriptions":
        let result = try host.first(messages.storySubscriptions(isHidden: linkedMessageFacadeField(fields["hidden"])))
        let owner = result.accountItem.map { item in
            [item.peer.id.toInt64(), item.hasUnseen, item.hasPending, item.storyCount, item.lastTimestamp] as [Any]
        }
        return ["owner": linkedMessageFacadeOptional(owner), "token": linkedMessageFacadeOptional(result.hasMoreToken),
            "peers": result.items.map { $0.peer.id.toInt64() }] as LinkedMessageFacadeFields
    case "storyPreloadCount":
        let high: Bool = try linkedMessageFacadeField(fields["high"])
        return try host.first(messages.preloadStorySubscriptions(isHidden: linkedMessageFacadeField(fields["hidden"]),
            preferHighQuality: .single(high))).count
    case "storiesReady":
        return try host.first(messages.peerStoriesAreReady(id: peer(), minId: linkedMessageFacadeField(fields["min"])))
    case "refreshStoryViews":
        return try host.terminal(messages.refreshStoryViews(peerId: peer(), ids: linkedMessageFacadeField(fields["ids"])))
    case "storyCounts":
        let peer = try peer()
        let ids: [Int32] = try linkedMessageFacadeField(fields["ids"])
        return try host.first(account.postbox.transaction { tx -> LinkedMessageFacadeFields in
            func views(_ entry: CodableEntry?) -> Any {
                guard case let .item(item)? = entry?.get(Stories.StoredItem.self) else { return NSNull() }
                return linkedMessageFacadeOptional(item.views?.seenCount)
            }
            let items = tx.getStoryItems(peerId: peer)
            return ["items": ids.map { id in views(items.first { $0.id == id }?.value) },
                "direct": ids.map { views(tx.getStory(id: StoryId(peerId: peer, id: $0))) }]
        })
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedMessageFacade(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: LinkedMessageFacadeFields = [:]
    try host.withAccount { account, engine in
        let base = linkedMessageFacadeNow()
        let users: [Int64] = try linkedMessageFacadeField(input["users"])
        if !users.isEmpty { try host.seedUsers(users, in: account) }
        let channels: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(input["channels"])
        let peers = try channels.map(linkedMessageFacadeChannel)
        let rowFields: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(input["rows"])
        let rows = try rowFields.map { try linkedMessageFacadeStore($0, base: base) }
        let draftFields: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(input["drafts"])
        let drafts = try draftFields.map { fields in
            try (linkedMessageFacadePeer(fields["peer"]), fields["thread"] as? Int64,
                SynchronizeableChatInputState(replySubject: nil, text: linkedMessageFacadeField(fields["text"]), entities: [],
                    timestamp: linkedMessageFacadeField(fields["date"]), textSelection: nil, messageEffectId: nil, suggestedPost: nil))
        }
        let storiesFields: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(input["stories"])
        let stories = try storiesFields.map { fields in
            let entries: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(fields["items"])
            return try (linkedMessageFacadePeer(fields["peer"]), entries.map(linkedMessageFacadeStory))
        }
        let membership: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(input["chatList"])
        let memberships = try membership.map { fields in
            try (linkedMessageFacadePeer(fields["peer"]), fields["group"] as? Int32)
        }
        let location: AddMessagesLocation = (input["upper"] as? Bool == true) ? .UpperHistoryBlock : .Random
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated })
            if !rows.isEmpty { _ = tx.addMessages(rows, location: location) }
            for (peer, thread, draft) in drafts { _internal_updateChatInputState(transaction: tx, peerId: peer, threadId: thread, inputState: draft) }
            for (peer, items) in stories { tx.setStoryItems(peerId: peer, items: items) }
            for (peer, group) in memberships {
                let groupId = group.map { $0 == 0 ? PeerGroupId.root : PeerGroupId.group($0) }
                if let groupId {
                    tx.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: nil, minTimestamp: nil))
                } else {
                    tx.updatePeerChatListInclusion(peer, inclusion: .notIncluded)
                }
            }
        })
        let replies: [String: [Any]] = try linkedMessageFacadeField(input["replies"])
        for (method, values) in replies {
            engine.enqueue(method, try values.map { value in
                if let error = value as? String { return .error(error) }
                let bytes: [UInt8] = try linkedMessageFacadeField(value)
                return .value(Data(bytes))
            })
        }
        let methods: [String] = try linkedMessageFacadeField(input["methods"])
        let actions: [LinkedMessageFacadeFields] = try linkedMessageFacadeField(input["actions"])
        var saved: [String: Message] = [:]
        let trace = try actions.map { try linkedMessageFacadeAction($0, account: account, host: host, base: base, saved: &saved) }
        result = ["trace": trace, "payloads": Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })]
        if input["clock"] as? Bool == true { result["base"] = base }
    }
    return result
}
#endif
