#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func msgUtilsParse(_ value: Any?) -> Any? {
    (value as? [UInt8]).flatMap { Api.parse(Buffer(data: Data($0))) }
}

private func msgUtilsPeers(_ value: Any?) -> [PeerId: Peer] {
    var result: [PeerId: Peer] = [:]
    for item in (value as? [Any]) ?? [] {
        switch msgUtilsParse(item) {
        case let user as Api.User:
            let peer = TelegramUser(user: user)
            result[peer.id] = peer
        case let chat as Api.Chat:
            let peer = parseTelegramGroupOrChannel(chat: chat)!
            result[peer.id] = peer
        default:
            fatalError("unparsed peer")
        }
    }
    return result
}

private func msgUtilsId(_ value: [Int64]) -> MessageId {
    MessageId(peerId: PeerId(value[0]), namespace: Int32(value[1]), id: Int32(value[2]))
}

private func msgUtilsAttribute(_ value: [Any]) -> MessageAttribute {
    let number = { (index: Int) -> Int64 in value[index] as! Int64 }
    switch value[0] as! String {
    case "outgoingEphemeral":
        return EphemeralOutgoingMessageAttribute(botPeerId: PeerId(number(1)), randomId: 1, state: EphemeralOutgoingMessageAttribute.State(rawValue: Int32(number(2)))!)
    case "ephemeral":
        return EphemeralMessageAttribute(receiverId: number(1))
    case "replacement":
        return EphemeralReplacementMessageAttribute(state: EphemeralReplacementMessageAttribute.State(rawValue: Int32(number(1)))!, replacementMessageId: msgUtilsId(value[2] as! [Int64]), receiverId: 1)
    case "sending":
        return OutgoingMessageInfoAttribute(uniqueId: 1, flags: [], acknowledged: number(1) != 0, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)
    case "processing":
        return PendingProcessingMessageAttribute(approximateCompletionTime: Int32(number(1)))
    case "autoclear":
        return AutoclearTimeoutMessageAttribute(timeout: Int32(number(1)), countdownBeginTime: nil)
    case "preview":
        return WebpagePreviewMessageAttribute(leadingPreview: number(1) != 0, forceLargeMedia: nil, isManuallyAdded: false, isSafe: true)
    case "invert":
        return InvertMediaMessageAttribute()
    case "derived":
        return DerivedDataMessageAttribute(data: [:])
    case "guest":
        return GuestChatMessageAttribute(peerId: PeerId(number(1)))
    case "videoTimestamp":
        return ForwardVideoTimestampAttribute(timestamp: Int32(number(1)))
    case "businessBot":
        return InlineBusinessBotMessageAttribute(peerId: PeerId(number(1)), title: nil)
    case "ad":
        return AdMessageAttribute(opaqueId: Data([1]), messageType: .sponsored, url: "u", buttonText: "b", sponsorInfo: nil, additionalInfo: nil, canReport: false, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)
    case "pendingReactions":
        let reactions = (value[2] as! [[Any]]).map { item in
            PendingReactionsMessageAttribute.PendingReaction(value: .custom(item[0] as! Int64), sendAsPeerId: (item.count > 1 ? item[1] as? Int64 : nil).map { PeerId($0) })
        }
        return PendingReactionsMessageAttribute(accountPeerId: (value[1] as? Int64).map { PeerId($0) }, reactions: reactions, isLarge: false, storeAsRecentlyUsed: false, isTags: false)
    case "pendingStars":
        let privacy: TelegramPaidReactionPrivacy
        switch value[3] as! String {
        case "anonymous": privacy = .anonymous
        case "default": privacy = .default
        default: privacy = .peer(PeerId(Int64(value[3] as! String)!))
        }
        return PendingStarsReactionsMessageAttribute(accountPeerId: (value[1] as? Int64).map { PeerId($0) }, count: Int32(number(2)), privacy: privacy)
    default:
        fatalError("unknown attribute")
    }
}

private func msgUtilsStore(_ spec: [String: Any]) -> StoreMessage {
    let api = msgUtilsParse(spec["bytes"]) as! Api.Message
    let namespace = (spec["namespace"] as? Int32) ?? Namespaces.Message.Cloud
    var stored = StoreMessage(apiMessage: api, accountPeerId: PeerId(1000), peerIsForum: false, namespace: namespace)!
    let extra = ((spec["extra"] as? [[Any]]) ?? []).map(msgUtilsAttribute)
    stored = stored.withUpdatedAttributes(stored.attributes + extra)
    if let flags = spec["flags"] as? UInt32 {
        stored = stored.withUpdatedFlags(StoreMessageFlags(rawValue: flags))
    }
    return stored
}

private func msgUtilsMessage(_ spec: [String: Any]) -> Message {
    var associated = SimpleDictionary<MessageId, Message>()
    for item in (spec["associated"] as? [[String: Any]]) ?? [] {
        let message = msgUtilsMessage(item)
        associated[message.id] = message
    }
    let message = locallyRenderedMessage(message: msgUtilsStore(spec), peers: msgUtilsPeers(spec["peers"]), associatedMessages: associated)!
    guard let extras = spec["extras"] as? [String: [[Int64]]] else { return message }
    var media: [MediaId: Media] = [:]
    for item in extras["media"] ?? [] {
        media[MediaId(namespace: Int32(item[0]), id: item[1])] = TelegramMediaExpiredContent(data: .image)
    }
    var stories: [StoryId: CodableEntry] = [:]
    for item in extras["stories"] ?? [] {
        stories[StoryId(peerId: PeerId(item[0]), id: Int32(item[1]))] = CodableEntry(data: Data([1]))
    }
    return Message(stableId: message.stableId, stableVersion: message.stableVersion, id: message.id, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, groupInfo: message.groupInfo, threadId: message.threadId, timestamp: message.timestamp, flags: message.flags, tags: message.tags, globalTags: message.globalTags, localTags: message.localTags, customTags: message.customTags, forwardInfo: message.forwardInfo, author: message.author, text: message.text, attributes: message.attributes, media: message.media, peers: message.peers, associatedMessages: message.associatedMessages, associatedMessageIds: (extras["ids"] ?? []).map(msgUtilsId), associatedMedia: media, associatedThreadInfo: message.associatedThreadInfo, associatedStories: stories)
}

private func msgUtilsTraits(_ message: Message, timestamp: Int32) -> String {
    var result: [String] = []
    func text(_ name: String, _ value: Any?) {
        guard let value else { return }
        if let dumped = msgStoreDump(value) { result.append("\(name)=\(dumped)") }
    }
    func flag(_ name: String, _ value: Bool) {
        if value { result.append(name) }
    }
    let account = PeerId(1000)
    let settings = ContentSettings(ignoreContentRestrictionReasons: [], addContentRestrictionReasons: [])
    text("forwardParams", ephemeralForwardParams(message))
    text("replyBot", ephemeralReplyBotPeerId(message, accountPeerId: account))
    text("replacement", message.activeEphemeralReplacementMessage?.id)
    result.append("callback=\(msgStoreDump(message.callbackTargetMessageId)!)")
    flag("outgoingEphemeral", message.ephemeralOutgoingAttribute != nil)
    text("keyboard", message.visibleButtonKeyboardMarkup?.flags.rawValue)
    text("placeholder", message.visibleReplyMarkupPlaceholder)
    flag("muted", message.muted)
    flag("personal", message.personal)
    flag("setupReply", message.requestsSetupReply)
    flag("scam", message.isScam)
    flag("fake", message.isFake)
    flag("sourceReference", message.sourceReference != nil)
    flag("sourceAuthor", message.sourceAuthorInfo != nil)
    text("author", message.effectiveAuthor.map { msgStorePeer($0.id) })
    flag("incoming", message.effectivelyIncoming(account))
    flag("failed", message.effectivelyFailed(timestamp: timestamp))
    flag("protected", message.isCopyProtected())
    flag("sensitive", message.isSensitiveContent(platform: "ios", contentSettings: settings))
    text("secretDuration", message.secretMediaDuration)
    flag("sent", message.isSentOrAcknowledged)
    flag("ad", message.adAttribute != nil)
    flag("factCheck", message.factCheckAttribute != nil)
    flag("businessBot", message.inlineBotAttribute != nil)
    flag("derived", message.derivedDataAttribute != nil)
    flag("videoTimestamp", message.forwardVideoTimestampAttribute != nil)
    flag("guest", message.guestChatAttribute != nil)
    flag("ephemeral", message.isEphemeral)
    flag("reactions", message.reactionsAttribute != nil)
    flag("hasReactions", message.hasReactions)
    text("effective", message.effectiveReactionsAttribute(isTags: true))
    text("effectiveList", message.effectiveReactions(isTags: false))
    let merged = mergedMessageReactionsAndPeers(accountPeerId: account, accountPeer: message.peers[account].map(EnginePeer.init), message: message)
    if !merged.peers.isEmpty {
        result.append("reactors=" + merged.peers.map { "\(msgStoreDump($0.0)!):\(msgStorePeer($0.1.id))" }.joined(separator: ","))
    }
    flag("entities", message.textEntitiesAttribute != nil)
    flag("restricted", message.restrictedContentAttribute != nil)
    flag("paidContent", message.paidContent != nil)
    text("signature", message.authorSignatureAttribute?.signature)
    text("stars", message.paidStarsAttribute?.stars.value)
    flag("preview", message.webpagePreviewAttribute != nil)
    flag("invert", message.invertMedia)
    flag("invertAttribute", message.invertMediaAttribute != nil)
    flag("processing", message.pendingProcessingAttribute != nil)
    flag("tagReactions", message.areReactionsTags(accountPeerId: account))
    flag("richText", message.richText != nil)
    text("effectiveMedia", message.effectiveMedia.map { $0.id.flatMap { msgStoreDump($0) } ?? String(describing: type(of: $0)) })
    text("engineMedia", EngineMessage(message).effectiveMedia.count)
    flag("hidesMedia", message.hidesMediaInNotifications)
    return result.joined(separator: " ")
}

private func msgUtilsGroups<Key: Hashable>(_ value: [Key: [MessageId]], key: (Key) -> String) -> [String] {
    value.map { "\(key($0.key)):" + $0.value.map { msgStoreDump($0)! }.sorted().joined(separator: ",") }.sorted()
}

func observeLinkedMsgUtils(_ input: [String: Any]) throws -> Any {
    switch input["op"] as! String {
    case "traits":
        let message = msgUtilsMessage(input)
        let timestamp = (input["now"] as? Int32) ?? 0
        return msgUtilsTraits(message, timestamp: timestamp)
    case "replaced":
        let message = msgUtilsMessage(input).withAppliedEphemeralReplacementMessage()
        return [msgStorePeer(message.id.peerId) + " " + message.text, msgStoreDump(message.attributes) ?? "-", msgStoreDump(message.media) ?? "-", message.peers.map { msgStorePeer($0.0) }.sorted(), message.associatedMessageIds.map { msgStoreDump($0)! }] as [Any]
    case "merged":
        let message = msgUtilsMessage(input).withAppliedEphemeralReplacementMessage()
        return [
            message.text,
            message.associatedMessages.map { msgStoreDump($0.0)! }.sorted(),
            message.associatedMessageIds.map { msgStoreDump($0)! },
            message.associatedMedia.keys.map { msgStoreDump($0)! }.sorted(),
            message.associatedStories.keys.map { "\(msgStorePeer($0.peerId))/\($0.id)" }.sorted()
        ] as [Any]
    case "rendered":
        let stored = msgUtilsStore(input)
        let peers = msgUtilsPeers(input["peers"])
        var accumulated = AccumulatedPeers()
        accumulated.peers = peers
        let render = { (message: Message?) -> Any in
            guard let message else { return "-" }
            let forward = message.forwardInfo.map { "\($0.author.map { msgStorePeer($0.id) } ?? "-")/\($0.source.map { msgStorePeer($0.id) } ?? "-")" } ?? "-"
            return [message.peers.map { msgStorePeer($0.0) }.sorted().joined(separator: ","), message.author.map { msgStorePeer($0.id) } ?? "-", forward, message.text, message.flags.rawValue, message.timestamp] as [Any]
        }
        let partial = StoreMessage(id: .Partial(PeerId(10), 0), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [])
        return [
            render(locallyRenderedMessage(message: stored, peers: peers)),
            render(locallyRenderedMessage(message: stored, peers: accumulated)),
            render(locallyRenderedMessage(message: partial, peers: peers)),
            render(locallyRenderedMessage(message: partial, peers: accumulated))
        ]
    case "group":
        let rows = input["ids"] as! [[Int64]]
        let ids = rows.map(msgUtilsId)
        let threaded = rows.map { MessageAndThreadId(messageId: msgUtilsId($0), threadId: $0.count > 3 ? $0[3] : nil) }
        let peerKey = { (key: PeerId) in msgStorePeer(key) }
        let threadKey = { (key: PeerAndThreadId) in "\(msgStorePeer(key.peerId))/\(key.threadId.map { "\($0)" } ?? "-")" }
        var replies = ReferencedReplyMessageIds()
        for (index, id) in ids.enumerated() {
            replies.add(sourceId: id, targetId: ids[ids.count - 1 - index])
        }
        let grouped = messagesIdsGroupedByPeerId(replies).map { key, value in
            "\(msgStorePeer(key)):" + value.targetIdsBySourceId.map { "\(msgStoreDump($0.key)!)>\(msgStoreDump($0.value)!)" }.sorted().joined(separator: ",")
        }.sorted()
        return [
            msgUtilsGroups(messagesIdsGroupedByPeerId(Set(ids)), key: peerKey),
            msgUtilsGroups(messagesIdsGroupedByPeerId(ids), key: peerKey),
            msgUtilsGroups(messagesIdsGroupedByPeerId(Set(threaded)), key: threadKey),
            msgUtilsGroups(messagesIdsGroupedByPeerId(threaded), key: threadKey),
            grouped
        ]
    case "media":
        return _internal_parseMediaAttachment(data: Data(input["bytes"] as! [UInt8])).flatMap { msgStoreDump($0) } ?? "-"
    case "effect":
        let file = telegramMediaFileFromApiDocument(msgUtilsParse(input["document"]) as! Api.Document, altDocuments: [])!
        let effects = (input["effects"] as! [Int64]).map {
            AvailableMessageEffects.MessageEffect(id: $0, isPremium: false, emoticon: "e\($0)", staticIcon: nil, effectSticker: TelegramMediaFile.Accessor(file), effectAnimation: nil)
        }
        let available = (input["available"] as! Bool) ? AvailableMessageEffects(hash: 1, messageEffects: effects) : nil
        return msgUtilsMessage(input).messageEffect(availableMessageEffects: available)?.emoticon ?? "-"
    case "isSending":
        return (input["flags"] as! [UInt32]).map { MessageFlags(rawValue: $0).isSending }
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
