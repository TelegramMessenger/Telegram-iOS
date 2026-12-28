#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias EqFields = [String: Any]

private func eqInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func eqInt32(_ value: Any?) -> Int32 {
    (value as! NSNumber).int32Value
}

private func eqOptionalInt(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func eqOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func eqPeer(_ value: Any?) -> PeerId {
    PeerId(eqInt(value))
}

private func eqId(_ fields: EqFields) -> MessageId {
    MessageId(peerId: eqPeer(fields["peer"]), namespace: eqInt32(fields["ns"]), id: eqInt32(fields["id"]))
}

private func eqIdRow(_ id: MessageId) -> [Any] {
    [id.peerId.toInt64(), id.namespace, id.id]
}

private func eqEntities(_ value: Any?) -> [MessageTextEntity] {
    (value as? [EqFields] ?? []).map { fields in
        let range = Int(eqInt(fields["from"])) ..< Int(eqInt(fields["to"]))
        switch fields["type"] as? String {
        case "hashtag": return MessageTextEntity(range: range, type: .Hashtag)
        case "emoji": return MessageTextEntity(range: range, type: .CustomEmoji(stickerPack: nil, fileId: eqInt(fields["file"])))
        default: return MessageTextEntity(range: range, type: .Bold)
        }
    }
}

private func eqEntityRows(_ entities: [MessageTextEntity]) -> [Any] {
    entities.map { entity in
        let kind: String
        switch entity.type {
        case .Bold: kind = "bold"
        case .Hashtag: kind = "hashtag"
        case let .CustomEmoji(_, fileId): kind = "emoji:\(fileId)"
        default: kind = "other"
        }
        return [entity.range.lowerBound, entity.range.upperBound, kind] as [Any]
    }
}

private func eqFile(_ fields: EqFields) -> TelegramMediaFile {
    let id = eqInt(fields["id"])
    let kind = fields["kind"] as? String ?? "document"
    var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: "file.bin")]
    switch kind {
    case "voice": attributes = [.Audio(isVoice: true, duration: 1, title: nil, performer: nil, waveform: nil)]
    case "instant": attributes = [.Video(duration: 1, size: PixelDimensions(width: 10, height: 10), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
    case "sticker": attributes = [.CustomEmoji(isPremium: false, isSingleColor: false, alt: "x", packReference: nil)]
    default: break
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: fields["partial"] as? Bool == true ? .savedSticker : nil,
        resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
        mimeType: "application/x-fixture", size: 3, attributes: attributes, alternativeRepresentations: [])
}

private func eqMedia(_ fields: EqFields) -> Media {
    switch fields["type"] as! String {
    case "image":
        let id = eqInt(fields["id"])
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20),
            resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [representation],
            immediateThumbnailData: nil, reference: nil, partialReference: fields["partial"] as? Bool == true ? .recentSticker : nil, flags: [])
    case "file":
        return eqFile(fields)
    case "map":
        return TelegramMediaMap(latitude: 1.5, longitude: 2.5, heading: nil, accuracyRadius: nil, venue: nil,
            liveBroadcastingTimeout: (fields["live"] as? NSNumber)?.int32Value, liveProximityNotificationRadius: nil)
    case "action":
        return TelegramMediaAction(action: .historyScreenshot)
    case "widget":
        return TelegramMediaWidget(width: 0, height: 0, payload: Data([1]))
    default:
        return TelegramMediaContact(firstName: "Ada", lastName: "", phoneNumber: "1", peerId: nil, vCardData: nil)
    }
}

private func eqPartial(_ value: PartialMediaReference?) -> Any {
    guard let value else { return NSNull() }
    switch value {
    case .message: return "message"
    case .webPage: return "webPage"
    case .stickerPack: return "stickerPack"
    case .savedGif: return "savedGif"
    case .savedSticker: return "savedSticker"
    case .recentSticker: return "recentSticker"
    case .savedMusic: return "savedMusic"
    }
}

private func eqMediaRow(_ media: Media) -> [Any] {
    if let image = media as? TelegramMediaImage {
        return ["image", image.imageId.namespace, image.imageId.id, eqPartial(image.partialReference)]
    }
    if let file = media as? TelegramMediaFile {
        return ["file", file.fileId.namespace, file.fileId.id, eqPartial(file.partialReference)]
    }
    if let map = media as? TelegramMediaMap {
        return ["map", eqOptional(map.liveBroadcastingTimeout)]
    }
    if media is TelegramMediaAction { return ["action"] }
    if let widget = media as? TelegramMediaWidget { return ["widget", widget.isCopy] }
    if media is TelegramMediaContact { return ["contact"] }
    return ["other"]
}

private func eqButton(_ fields: EqFields) -> ReplyMarkupButton {
    let action: ReplyMarkupButtonAction
    switch fields["action"] as! String {
    case "url": action = .url("https://a.test")
    case "auth": action = .urlAuth(url: "https://b.test", buttonId: 7)
    case "switch": action = .switchInline(samePeer: true, query: "q", peerTypes: [])
    default: action = .text
    }
    return ReplyMarkupButton(title: fields["title"] as! String, titleWhenForwarded: fields["forwarded"] as? String, action: action, style: nil)
}

private func eqRichPage(_ text: String) -> InstantPage {
    InstantPage(blocks: [.paragraph(.plain(text))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
}

private func eqAttribute(_ fields: EqFields) -> MessageAttribute {
    switch fields["type"] as! String {
    case "entities": return TextEntitiesMessageAttribute(entities: eqEntities(fields["entities"]))
    case "rich": return RichTextMessageAttribute(instantPage: eqRichPage(fields["text"] as! String), fullInstantPage: nil)
    case "inlineBot": return InlineBotMessageAttribute(peerId: eqPeer(fields["peer"]), title: nil)
    case "content": return OutgoingContentInfoMessageAttribute(flags: .disableLinkPreviews)
    case "markup":
        let rows = (fields["rows"] as! [[EqFields]]).map { ReplyMarkupRow(buttons: $0.map(eqButton)) }
        return ReplyMarkupMessageAttribute(rows: rows, flags: [], placeholder: "p")
    case "context": return OutgoingChatContextResultMessageAttribute(queryId: 5, id: "r", hideVia: false, webpageUrl: nil)
    case "autoremove": return AutoremoveTimeoutMessageAttribute(timeout: eqInt32(fields["timeout"]), countdownBeginTime: nil)
    case "autoclear": return AutoclearTimeoutMessageAttribute(timeout: eqInt32(fields["timeout"]), countdownBeginTime: nil)
    case "notify": return NotificationInfoMessageAttribute(flags: .muted)
    case "schedule": return OutgoingScheduleInfoMessageAttribute(scheduleTime: eqInt32(fields["time"]), repeatPeriod: nil)
    case "quick": return OutgoingQuickReplyMessageAttribute(shortcut: "s")
    case "stickers": return EmbeddedMediaStickersMessageAttribute(files: [])
    case "emojiQuery": return EmojiSearchQueryMessageAttribute(query: "x")
    case "options": return ForwardOptionsMessageAttribute(hideNames: fields["names"] as! Bool, hideCaptions: fields["captions"] as! Bool)
    case "sendAs": return SendAsMessageAttribute(peerId: eqPeer(fields["peer"]))
    case "spoiler": return MediaSpoilerMessageAttribute()
    case "webpage": return WebpagePreviewMessageAttribute(leadingPreview: true, forceLargeMedia: nil, isManuallyAdded: true, isSafe: false)
    case "invert": return InvertMediaMessageAttribute()
    case "effect": return EffectMessageAttribute(id: 9)
    case "videoTime": return ForwardVideoTimestampAttribute(timestamp: eqInt32(fields["time"]))
    case "stars": return PaidStarsMessageAttribute(stars: StarsAmount(value: eqInt(fields["value"]), nanos: 0), postponeSending: false)
    case "suggested": return SuggestedPostMessageAttribute(amount: nil, timestamp: nil, state: .accepted)
    case "derived":
        var data: [String: CodableEntry] = [:]
        for key in fields["keys"] as! [String] {
            data[key] = CodableEntry(data: Data([1]))
        }
        return DerivedDataMessageAttribute(data: data)
    case "signature": return AuthorSignatureMessageAttribute(signature: fields["text"] as! String)
    case "views": return ViewCountMessageAttribute(count: 3)
    case "source": return ForwardSourceInfoAttribute(messageId: eqId(fields["message"] as! EqFields))
    case "info":
        return OutgoingMessageInfoAttribute(uniqueId: 77, flags: [], acknowledged: false, correlationId: nil,
            bubbleUpEmojiOrStickersets: [ItemCollectionId(namespace: 3, id: 4)], partialReference: nil)
    case "reply":
        return ReplyMessageAttribute(messageId: eqId(fields["message"] as! EqFields),
            threadMessageId: (fields["threadMessage"] as? EqFields).map(eqId),
            quote: (fields["quote"] as? EqFields).map(eqQuote), isQuote: fields["isQuote"] as? Bool ?? false,
            innerSubject: (fields["todo"] as? NSNumber).map { .todoItem($0.int32Value) })
    case "story": return ReplyStoryAttribute(storyId: StoryId(peerId: eqPeer(fields["peer"]), id: eqInt32(fields["id"])))
    case "ephemeral":
        return EphemeralOutgoingMessageAttribute(botPeerId: eqPeer(fields["bot"]), randomId: 0, state: .sending, isWelcomeTemplate: false)
    case "received":
        return EphemeralMessageAttribute(receiverId: eqInt(fields["receiver"]))
    default: return ConsumableContentMessageAttribute(consumed: false)
    }
}

private func eqAttributes(_ value: Any?) -> [MessageAttribute] {
    (value as? [EqFields] ?? []).map(eqAttribute)
}

private func eqQuote(_ fields: EqFields) -> EngineMessageReplyQuote {
    let rich = (fields["rich"] as? [String]).map { $0.enumerated().map { index, text -> RichText in
        index == 0 ? .plain(text) : .bold(.plain(text))
    } }
    return EngineMessageReplyQuote(text: fields["text"] as! String, offset: eqOptionalInt(fields["offset"]).map { Int($0) },
        entities: eqEntities(fields["entities"]), media: (fields["media"] as? EqFields).map(eqMedia), richText: rich)
}

private func eqQuoteRow(_ quote: EngineMessageReplyQuote) -> EqFields {
    ["text": quote.text, "offset": eqOptional(quote.offset), "entities": eqEntityRows(quote.entities),
        "media": eqOptional(quote.media.map(eqMediaRow)), "rich": eqOptional(quote.richText.map { $0.map { $0.plainText } })]
}

private func eqAttributeRow(_ attribute: MessageAttribute, unique: Int64?) -> [Any] {
    if let value = attribute as? TextEntitiesMessageAttribute { return ["entities", eqEntityRows(value.entities)] }
    if let value = attribute as? OutgoingMessageInfoAttribute {
        return ["info", value.flags.rawValue, eqOptional(value.correlationId),
            value.bubbleUpEmojiOrStickersets.map { [Int64($0.namespace), $0.id] }, eqPartial(value.partialReference),
            value.uniqueId == unique]
    }
    if let value = attribute as? AutoremoveTimeoutMessageAttribute { return ["autoremove", value.timeout] }
    if let value = attribute as? AutoclearTimeoutMessageAttribute { return ["autoclear", value.timeout] }
    if let value = attribute as? ReplyMessageAttribute {
        var inner: Any = NSNull()
        if case let .todoItem(id) = value.innerSubject { inner = id }
        return ["reply", eqIdRow(value.messageId), eqOptional(value.threadMessageId.map(eqIdRow)),
            eqOptional(value.quote.map(eqQuoteRow)), value.isQuote, inner]
    }
    if let value = attribute as? ReplyStoryAttribute { return ["story", value.storyId.peerId.toInt64(), value.storyId.id] }
    if let value = attribute as? ForwardSourceInfoAttribute { return ["source", eqIdRow(value.messageId)] }
    if let value = attribute as? SourceReferenceMessageAttribute { return ["sourceReference", eqIdRow(value.messageId)] }
    if let value = attribute as? ForwardOptionsMessageAttribute { return ["options", value.hideNames, value.hideCaptions] }
    if let value = attribute as? SendAsMessageAttribute { return ["sendAs", value.peerId.toInt64()] }
    if let value = attribute as? InlineBotMessageAttribute { return ["inlineBot", eqOptional(value.peerId?.toInt64())] }
    if let value = attribute as? ConsumableContentMessageAttribute { return ["consumable", value.consumed] }
    if let value = attribute as? NotificationInfoMessageAttribute { return ["notify", value.flags.rawValue] }
    if let value = attribute as? OutgoingScheduleInfoMessageAttribute { return ["schedule", value.scheduleTime] }
    if attribute is OutgoingQuickReplyMessageAttribute { return ["quick"] }
    if let value = attribute as? PaidStarsMessageAttribute { return ["stars", value.stars.value] }
    if let value = attribute as? DerivedDataMessageAttribute { return ["derived", value.data.keys.sorted()] }
    if let value = attribute as? AuthorSignatureMessageAttribute { return ["signature", value.signature] }
    if let value = attribute as? ViewCountMessageAttribute { return ["views", value.count] }
    if let value = attribute as? ForwardVideoTimestampAttribute { return ["videoTime", value.timestamp] }
    if let value = attribute as? ReplyMarkupMessageAttribute {
        let rows = value.rows.map { row in row.buttons.map { button -> [Any] in
            var action = "other"
            switch button.action {
            case .url: action = "url"
            case .urlAuth: action = "auth"
            case let .switchInline(samePeer, query, _): action = "switch:\(samePeer):\(query)"
            default: break
            }
            return [button.title, action]
        } }
        return ["markup", rows, eqOptional(value.placeholder)]
    }
    if let value = attribute as? EphemeralOutgoingMessageAttribute {
        return ["ephemeral", value.botPeerId.toInt64(), value.randomId == unique, value.state.rawValue, value.isWelcomeTemplate]
    }
    return [String(describing: type(of: attribute))]
}

private func eqRow(_ message: Message) -> EqFields {
    var forward: Any = NSNull()
    if let value = message.forwardInfo {
        forward = [eqOptional(value.author?.id.toInt64()), eqOptional(value.source?.id.toInt64()),
            eqOptional(value.sourceMessageId.map(eqIdRow)), value.date, eqOptional(value.authorSignature)] as [Any]
    }
    return ["id": [message.id.namespace, message.id.id] as [Any], "ts": message.timestamp,
        "flags": message.id.peerId.namespace == Namespaces.Peer.SecretChat ? NSNull() : message.flags.rawValue as Any,
        "text": message.text, "thread": eqOptional(message.threadId), "author": eqOptional(message.author?.id.toInt64()),
        "group": eqOptional(message.groupingKey), "tags": message.tags.rawValue, "global": message.globalTags.rawValue,
        "local": message.localTags.rawValue, "forward": forward, "unique": message.globallyUniqueId != nil,
        "attributes": message.attributes.map { eqAttributeRow($0, unique: message.globallyUniqueId) },
        "media": message.media.map(eqMediaRow)]
}

private func eqStored(_ fields: EqFields) -> StoreMessage {
    let forward = (fields["forward"] as? EqFields).map { value in
        StoreMessageForwardInfo(authorId: eqOptionalInt(value["author"]).map { PeerId($0) },
            sourceId: eqOptionalInt(value["source"]).map { PeerId($0) },
            sourceMessageId: (value["message"] as? EqFields).map(eqId), date: eqInt32(value["date"]),
            authorSignature: value["signature"] as? String, psaType: nil, flags: [])
    }
    return StoreMessage(id: eqId(fields), customStableId: nil, globallyUniqueId: nil, groupingKey: eqOptionalInt(fields["group"]),
        threadId: eqOptionalInt(fields["thread"]), timestamp: eqInt32(fields["ts"]),
        flags: StoreMessageFlags(rawValue: UInt32(eqInt(fields["flags"] ?? 0))), tags: [], globalTags: [], localTags: [],
        forwardInfo: forward, authorId: eqOptionalInt(fields["author"]).map { PeerId($0) }, text: fields["text"] as? String ?? "",
        attributes: eqAttributes(fields["attributes"]), media: (fields["media"] as? [EqFields] ?? []).map(eqMedia))
}

private func eqPeerFixture(_ fields: EqFields) -> Peer {
    let id = eqPeer(fields["id"])
    switch fields["kind"] as! String {
    case "user":
        var flags: UserInfoFlags = []
        if fields["requireStars"] as? Bool == true { flags.insert(.requireStars) }
        let botInfo = fields["bot"] as? Bool == true ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil
        return TelegramUser(id: id, accessHash: .personal(5), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: botInfo, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: eqPeer(fields["user"]), accessHash: 9, role: .creator,
            embeddedState: .active, messageAutoremoveTimeout: (fields["timeout"] as? NSNumber)?.int32Value)
    default:
        let infoFlags = Int32(eqOptionalInt(fields["infoFlags"]) ?? 0)
        let info: TelegramChannelInfo = fields["kind"] as! String == "broadcast"
            ? .broadcast(.init(flags: .init(rawValue: infoFlags))) : .group(.init(flags: .init(rawValue: infoFlags)))
        var flags: TelegramChannelFlags = []
        if fields["forum"] as? Bool == true { flags.insert(.isForum) }
        if fields["creator"] as? Bool == true { flags.insert(.isCreator) }
        var rights: TelegramChatAdminRights?
        if fields["anonymous"] as? Bool == true {
            rights = TelegramChatAdminRights(rights: [.canBeAnonymous])
        } else if fields["admin"] as? Bool == true {
            rights = TelegramChatAdminRights(rights: [.canChangeInfo])
        }
        return TelegramChannel(id: id, accessHash: .personal(6), title: "Channel \(id.id._internalGetInt64Value())", username: nil,
            photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil,
            adminRights: rights, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
            subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: eqOptionalInt(fields["stars"]).map { StarsAmount(value: $0, nanos: 0) }, linkedMonoforumId: nil)
    }
}

private func eqCachedData(_ fields: EqFields) -> CachedPeerData {
    let timer = (fields["autoremove"] as? NSNumber).map { $0.int32Value }
    let autoremove: CachedPeerAutoremoveTimeout = .known(timer.map { .init(peerValue: $0) })
    switch fields["kind"] as! String {
    case "group": return CachedGroupData().withUpdatedAutoremoveTimeout(autoremove)
    case "channel": return CachedChannelData().withUpdatedAutoremoveTimeout(autoremove)
    default:
        var data = CachedUserData().withUpdatedAutoremoveTimeout(autoremove)
        if let stars = eqOptionalInt(fields["stars"]) {
            data = data.withUpdatedSendPaidMessageStars(StarsAmount(value: stars, nanos: 0))
        }
        if let settings = eqOptionalInt(fields["settings"]) {
            data = data.withUpdatedPeerStatusSettings(PeerStatusSettings(flags: .init(rawValue: Int32(settings))))
        }
        return data
    }
}

private func eqReference(_ fields: EqFields) -> AnyMediaReference {
    let media = eqMedia(fields)
    switch fields["reference"] as? String {
    case "gif": return .savedGif(media: media)
    case "sticker": return .savedSticker(media: media)
    default: return .standalone(media: media)
    }
}

private func eqItem(_ fields: EqFields) -> EnqueueMessage {
    var attributes = eqAttributes(fields["attributes"])
    let thread = eqOptionalInt(fields["thread"])
    if fields["kind"] as! String == "forward" {
        return .forward(source: eqId(fields["source"] as! EqFields), threadId: thread,
            grouping: fields["grouping"] as? String == "none" ? .none : .auto, attributes: attributes,
            correlationId: eqOptionalInt(fields["correlation"]))
    }
    if let entities = fields["entities"] {
        attributes.insert(TextEntitiesMessageAttribute(entities: eqEntities(entities)), at: 0)
    }
    var inline: [MediaId: Media] = [:]
    for file in (fields["inline"] as? [EqFields] ?? []).map(eqFile) {
        inline[file.fileId] = file
    }
    let reply = (fields["reply"] as? EqFields).map { value in
        EngineMessageReplySubject(messageId: eqId(value), quote: (value["quote"] as? EqFields).map(eqQuote),
            innerSubject: (value["todo"] as? NSNumber).map { .todoItem($0.int32Value) })
    }
    let story = (fields["story"] as? EqFields).map { StoryId(peerId: eqPeer($0["peer"]), id: eqInt32($0["id"])) }
    let bubble = (fields["bubble"] as? [NSNumber] ?? []).map { ItemCollectionId(namespace: 1, id: $0.int64Value) }
    return .message(text: fields["text"] as? String ?? "", attributes: attributes, inlineStickers: inline,
        mediaReference: (fields["media"] as? EqFields).map(eqReference), threadId: thread, replyToMessageId: reply,
        replyToStoryId: story, localGroupingKey: eqOptionalInt(fields["group"]), correlationId: eqOptionalInt(fields["correlation"]),
        bubbleUpEmojiOrStickersets: bubble)
}

private func eqSummary(_ message: EnqueueMessage) -> [Any] {
    let attributes = message.attributes.map { eqAttributeRow($0, unique: nil) }
    switch message {
    case let .message(text, _, _, media, thread, reply, story, _, correlation, _):
        return ["message", text, eqOptional(media.map { eqMediaRow($0.media) }), eqOptional(thread),
            eqOptional(reply.map { eqIdRow($0.messageId) }), eqOptional(story.map { $0.id }), eqOptional(message.groupingKey),
            eqOptional(correlation), attributes]
    case let .forward(source, thread, grouping, _, correlation):
        return ["forward", eqIdRow(source), eqOptional(thread), grouping == .auto, eqOptional(message.groupingKey),
            eqOptional(correlation), attributes]
    }
}

private func eqJSON<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}

private func eqDecode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
    try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
}

private func eqCodec(_ fields: EqFields) throws -> Any {
    switch fields["kind"] as! String {
    case "inner":
        let value = try eqDecode(EngineMessageReplyInnerSubject.self, fields["json"]!)
        return try eqJSON(value)
    case "quote":
        let quote = eqQuote(fields["quote"] as! EqFields)
        let encoded = try eqJSON(quote) as! EqFields
        let decoded = try eqDecode(EngineMessageReplyQuote.self, encoded)
        return [eqQuoteRow(quote), encoded.keys.sorted(), eqQuoteRow(decoded), quote == decoded] as [Any]
    case "stored":
        var json = fields["json"] as! EqFields
        if let fragments = fields["fragments"] as? [String] {
            let encoder = PostboxEncoder()
            encoder.encodeObjectArray(fragments.map { RichText.plain($0) }, forKey: fields["key"] as! String)
            json["r"] = encoder.makeData().base64EncodedString()
        }
        return eqQuoteRow(try eqDecode(EngineMessageReplyQuote.self, json))
    case "equal":
        let quotes = (fields["quotes"] as! [EqFields]).map(eqQuote)
        return quotes.map { left in quotes.map { left == $0 } }
    case "resent":
        let attribute = eqAttribute(fields["attribute"] as! EqFields) as! ReplyMessageAttribute
        let subject = resentReplySubject(attribute)
        let decoded = try eqDecode(EngineMessageReplySubject.self, try eqJSON(subject))
        return [eqIdRow(subject.messageId), eqOptional(subject.quote.map(eqQuoteRow)), subject.innerSubject != nil, decoded == subject] as [Any]
    default:
        let message = eqItem(fields["item"] as! EqFields)
        let reply = EngineMessageReplySubject(messageId: eqId(fields["reply"] as! EqFields), quote: nil, innerSubject: nil)
        let variants = [
            message,
            message.withUpdatedReplyToMessageId(reply),
            message.withUpdatedReplyToStoryId(StoryId(peerId: PeerId(1301), id: 44)),
            message.withUpdatedAttributes { $0 + [InvertMediaMessageAttribute()] },
            message.withUpdatedGroupingKey { ($0 ?? 100) + 1 },
            message.withUpdatedCorrelationId(55),
            message.withUpdatedThreadId(66)
        ]
        return variants.map { eqSummary($0) + [eqOptional(unroutableEphemeralReplyTarget($0).map(eqIdRow))] }
    }
}

private func eqRows(_ account: Account, host: OfflineAccountCase, ids: [MessageId?]) throws -> Any {
    let rows = try host.first(account.postbox.transaction { transaction in
        ids.map { id in id.flatMap { transaction.getMessage($0) }.map(eqRow) }
    })
    return rows.map(eqOptional)
}

private func eqReadRow(_ transaction: Transaction, _ peer: PeerId) -> [Any] {
    (transaction.getCombinedPeerReadState(peer)?.states ?? []).map { namespace, state -> [Any] in
        switch state {
        case let .idBased(incoming, _, _, count, _): return [namespace, incoming, count]
        case let .indexBased(incoming, _, count, _): return [namespace, incoming.id.id, count]
        }
    }
}

private func eqSupport(_ fields: EqFields, account: Account, host: OfflineAccountCase) throws -> Any {
    let peer = eqPeer(fields["peer"])
    let items = (fields["items"] as! [EqFields]).map(eqItem)
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sendmore-support-\(UUID().uuidString)")
    let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false,
        useCaches: false, removeDatabaseOnError: true,
        accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    var support: Account? = Account(accountManager: accounts, id: AccountRecordId(rawValue: 2), basePath: account.basePath,
        testingEnvironment: true, postbox: account.postbox, network: account.network, networkArguments: account.networkArguments,
        peerId: account.peerId, auxiliaryMethods: account.auxiliaryMethods, supplementary: true, isSupportUser: true)
    defer {
        support = nil
        host.drainManager(accounts)
        try? FileManager.default.removeItem(at: directory)
    }
    return try host.first(account.postbox.transaction { transaction -> [Any] in
        if peer.namespace == Namespaces.Peer.SecretChat {
            transaction.resetIncomingReadStates([peer: [Namespaces.Message.SecretIncoming: .indexBased(
                maxIncomingReadIndex: MessageIndex.lowerBound(peerId: peer), maxOutgoingReadIndex: MessageIndex.lowerBound(peerId: peer),
                count: 1, markedUnread: false)]])
        } else {
            transaction.resetIncomingReadStates([peer: [Namespaces.Message.Cloud: .idBased(
                maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 0, count: 1, markedUnread: false)]])
        }
        let before = eqReadRow(transaction, peer)
        let ids = enqueueMessages(transaction: transaction, account: support!, peerId: peer, messages: items.map { (false, $0) })
        return [before, eqReadRow(transaction, peer), ids.count]
    })
}

private func eqAction(_ fields: EqFields, account: Account, host: OfflineAccountCase) throws -> Any {
    switch fields["op"] as! String {
    case "enqueue", "welcome":
        let peer = eqPeer(fields["peer"])
        let items = (fields["items"] as! [EqFields]).map(eqItem)
        let signal = fields["op"] as! String == "welcome"
            ? enqueueWelcomeMessages(account: account, peerId: peer, messages: items)
            : enqueueMessages(account: account, peerId: peer, messages: items)
        let ids = try host.first(signal)
        return try eqRows(account, host: host, ids: ids)
    case "local":
        let peer = eqPeer(fields["peer"])
        let items = (fields["items"] as! [EqFields]).map(eqItem)
        let disable = fields["keepTimers"] as? Bool != true
        let rekey = fields["rekey"] as? Bool == true
        let ids = try host.first(account.postbox.transaction { transaction in
            enqueueMessages(transaction: transaction, account: account, peerId: peer, messages: items.map { (false, $0) },
                disableAutoremove: disable, transformGroupingKeysWithPeerId: rekey)
        })
        return try eqRows(account, host: host, ids: ids)
    case "support":
        return try eqSupport(fields, account: account, host: host)
    case "resend":
        return try host.terminal(resendMessages(account: account, messageIds: (fields["ids"] as! [EqFields]).map(eqId)))
    case "dump":
        let peer = eqPeer(fields["peer"])
        let namespaces = (fields["namespaces"] as! [NSNumber]).map { $0.int32Value }
        return try host.first(account.postbox.transaction { transaction -> [Any] in
            namespaces.flatMap { namespace -> [Message] in
                var messages: [Message] = []
                transaction.withAllMessages(peerId: peer, namespace: namespace) { message in
                    messages.append(message)
                    return true
                }
                return messages.sorted { $0.id.id < $1.id.id }
            }.map(eqRow)
        })
    case "recent":
        let emoji = try host.first(account.postbox.transaction { transaction -> [Any] in
            transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.LocalRecentEmoji).map { entry -> Any in
                guard let item = entry.contents.get(RecentEmojiItem.self) else { return NSNull() }
                switch item.content {
                case let .file(file): return file.fileId.id
                case let .text(text): return text
                }
            }
        })
        return [emoji, try host.first(_internal_recentlyUsedHashtags(postbox: account.postbox))] as [Any]
    case "peerState":
        let peer = eqPeer(fields["peer"])
        return try host.first(account.postbox.transaction { transaction -> [Any] in
            let cached = transaction.getPeerCachedData(peerId: peer) as? CachedUserData
            var included = true
            if case .notIncluded = transaction.getPeerChatListInclusion(peer) { included = false }
            return [eqOptional(cached?.peerStatusSettings?.flags.rawValue), included]
        })
    default:
        return try eqCodec(fields)
    }
}

func observeLinkedSendmoreEnqueue(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [Any] = []
    try host.withAccount { account, _ in
        switch input["transform"] as? String {
        case "replace":
            account.transformOutgoingMessageMedia = { _, _, _, _ in
                .single(.savedGif(media: eqMedia(["type": "image", "id": NSNumber(value: 999)])))
            }
        case "decline":
            account.transformOutgoingMessageMedia = { _, _, _, _ in .single(nil) }
        case "stall":
            account.transformOutgoingMessageMedia = { _, _, _, _ in .never() }
        default:
            break
        }
        let peers = (input["peers"] as? [EqFields] ?? []).map(eqPeerFixture)
        let rows = (input["rows"] as? [EqFields] ?? []).map(eqStored)
        let cached = input["cached"] as? [EqFields] ?? []
        let media = (input["media"] as? [EqFields] ?? []).map(eqMedia)
        _ = try host.first(account.postbox.transaction { transaction -> Void in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            for fields in cached {
                let data = eqCachedData(fields)
                transaction.updatePeerCachedData(peerIds: [eqPeer(fields["peer"])], update: { _, _ in data })
            }
            for fields in input["presences"] as? [EqFields] ?? [] {
                let presence = TelegramUserPresence(status: .present(until: eqInt32(fields["until"])), lastActivity: 0)
                transaction.updatePeerPresencesInternal(presences: [eqPeer(fields["peer"]): presence], merge: { _, new in new })
            }
            for value in media {
                transaction.storeMediaIfNotPresent(media: value)
            }
            _ = transaction.addMessages(rows, location: .Random)
        })
        result = try (input["actions"] as! [EqFields]).map { try eqAction($0, account: account, host: host) }
    }
    return result
}
#endif
