#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private typealias Fields = [String: Any]

private func valuesOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func valuesDouble(_ value: Any?) -> Double {
    (value as! NSNumber).doubleValue
}

private func valuesArea(_ fields: Fields) -> MediaArea {
    let c = fields["at"] as! [Any]
    let coordinates = MediaArea.Coordinates(x: valuesDouble(c[0]), y: valuesDouble(c[1]), width: valuesDouble(c[2]), height: valuesDouble(c[3]), rotation: valuesDouble(c[4]), cornerRadius: (c[5] as? NSNumber)?.doubleValue)
    switch fields["kind"] as! String {
    case "venue":
        let venue = (fields["venue"] as? [Any]).map { v in
            MapVenue(title: v[0] as! String, address: v[1] as? String, provider: v[2] as? String, id: v[3] as? String, type: v[4] as? String)
        }
        let address = (fields["address"] as? [Any]).map { a in
            MapGeoAddress(country: a[0] as! String, state: a[1] as? String, city: a[2] as? String, street: a[3] as? String)
        }
        return .venue(coordinates: coordinates, venue: .init(latitude: valuesDouble(fields["lat"]), longitude: valuesDouble(fields["lon"]), venue: venue, address: address, queryId: (fields["query"] as? NSNumber)?.int64Value, resultId: fields["result"] as? String))
    case "reaction":
        let reaction: MessageReaction.Reaction
        if let builtin = fields["reaction"] as? String {
            reaction = builtin == "stars" ? .stars : .builtin(builtin)
        } else {
            reaction = .custom((fields["reaction"] as! NSNumber).int64Value)
        }
        var flags = MediaArea.ReactionFlags()
        if fields["dark"] as! Bool {
            flags.insert(.isDark)
        }
        if fields["flipped"] as! Bool {
            flags.insert(.isFlipped)
        }
        return .reaction(coordinates: coordinates, reaction: reaction, flags: flags)
    case "message":
        let id = fields["message"] as! [NSNumber]
        return .channelMessage(coordinates: coordinates, messageId: MessageId(peerId: PeerId(id[0].int64Value), namespace: id[1].int32Value, id: id[2].int32Value))
    case "link":
        return .link(coordinates: coordinates, url: fields["url"] as! String)
    case "weather":
        return .weather(coordinates: coordinates, emoji: fields["emoji"] as! String, temperature: valuesDouble(fields["temperature"]), color: (fields["color"] as! NSNumber).int32Value)
    default:
        return .starGift(coordinates: coordinates, slug: fields["slug"] as! String)
    }
}

private func valuesDescribe(_ area: MediaArea?) -> Any {
    guard let area else {
        return NSNull()
    }
    let c = area.coordinates
    let at: [Any] = [c.x, c.y, c.width, c.height, c.rotation, valuesOptional(c.cornerRadius)]
    switch area {
    case let .venue(_, venue):
        let place: Any = venue.venue.map { [$0.title, valuesOptional($0.address), valuesOptional($0.provider), valuesOptional($0.id), valuesOptional($0.type)] as [Any] } ?? NSNull() as Any
        let address: Any = venue.address.map { [$0.country, valuesOptional($0.state), valuesOptional($0.city), valuesOptional($0.street)] as [Any] } ?? NSNull() as Any
        return ["venue", at, venue.latitude, venue.longitude, place, address, valuesOptional(venue.queryId), valuesOptional(venue.resultId)] as [Any]
    case let .reaction(_, reaction, flags):
        let value: Any
        switch reaction {
        case let .builtin(text): value = text
        case let .custom(id): value = id
        case .stars: value = "stars"
        }
        return ["reaction", at, value, flags.rawValue] as [Any]
    case let .channelMessage(_, id):
        return ["message", at, [id.peerId.toInt64(), id.namespace, id.id] as [Any]] as [Any]
    case let .link(_, url):
        return ["link", at, url] as [Any]
    case let .weather(_, emoji, temperature, color):
        return ["weather", at, emoji, temperature, color] as [Any]
    case let .starGift(_, slug):
        return ["gift", at, slug] as [Any]
    }
}

private func valuesDecode(_ data: Data) -> MediaArea? {
    PostboxDecoder(buffer: MemoryBuffer(data: data)).decode(MediaArea.self, forKey: "a")
}

private func valuesPeer(_ id: Int64) -> EnginePeer {
    .user(TelegramUser(id: PeerId(id), accessHash: nil, firstName: "p", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
}

private func valuesAttributes(_ variant: Set<String>) -> [MessageAttribute] {
    var attributes: [MessageAttribute] = [
        TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 1, type: .Bold)]),
        ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .builtin("y"), count: 2, chosenOrder: nil)], recentPeers: [], topPeers: []),
        AutoremoveTimeoutMessageAttribute(timeout: 5, countdownBeginTime: nil),
        EditedMessageAttribute(date: 70, isHidden: variant.contains("hiddenEdit")),
        OutgoingScheduleInfoMessageAttribute(scheduleTime: 90, repeatPeriod: 3),
        PendingProcessingMessageAttribute(approximateCompletionTime: 80),
        SourceAuthorInfoMessageAttribute(originalAuthor: PeerId(20), originalAuthorName: "s", orignalDate: 60, originalOutgoing: variant.contains("sourceOutgoing")),
    ]
    if variant.contains("attributeCount") {
        attributes.removeLast()
    }
    return attributes
}

private func valuesMessage(_ variant: Set<String>) -> EngineMessage {
    let has: (String) -> Bool = { variant.contains($0) }
    let media: [EngineMedia]
    if has("photo") {
        media = [EngineMedia(TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))]
    } else {
        media = [EngineMedia(TelegramMediaDice(emoji: has("media") ? "b" : "a"))]
    }
    let associated = EngineMessage(stableId: 9, stableVersion: 0, id: MessageId(peerId: PeerId(10), namespace: 0, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "r", attributes: [], media: [], peers: [:], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    return EngineMessage(
        stableId: has("stableId") ? 12 : 11,
        stableVersion: has("stableVersion") ? 3 : 2,
        id: MessageId(peerId: PeerId(10), namespace: 0, id: has("id") ? 6 : 5),
        globallyUniqueId: has("globallyUniqueId") ? 101 : 100,
        groupingKey: has("groupingKey") ? 201 : 200,
        groupInfo: MessageGroupInfo(stableId: has("groupInfo") ? 8 : 7),
        threadId: has("threadId") ? 41 : 40,
        timestamp: has("timestamp") ? 1001 : 1000,
        flags: has("flags") ? [.Incoming, .Unsent] : [.Incoming],
        tags: has("tags") ? [.pinned] : [.photoOrVideo],
        globalTags: has("globalTags") ? [] : [.Calls],
        localTags: has("localTags") ? [] : [.OutgoingLiveLocation],
        customTags: [MemoryBuffer(data: Data([1, 2]))],
        forwardInfo: MessageForwardInfo(author: nil, source: nil, sourceMessageId: nil, date: has("forwardInfo") ? 51 : 50, authorSignature: "f", psaType: nil, flags: []),
        author: valuesPeer(has("author") ? 30 : 20),
        text: has("text") ? "other" : "text",
        attributes: valuesAttributes(variant),
        media: media,
        peers: [PeerId(20): valuesPeer(20)],
        associatedMessages: [MessageId(peerId: PeerId(10), namespace: 0, id: 1): associated],
        associatedMessageIds: [MessageId(peerId: PeerId(10), namespace: 0, id: 1)],
        associatedMedia: [MediaId(namespace: 0, id: 4): TelegramMediaDice(emoji: "m")],
        associatedThreadInfo: Message.AssociatedThreadInfo(title: has("associatedThreadInfo") ? "u" : "t", icon: 3, iconColor: 4, isClosed: false),
        associatedStories: [StoryId(peerId: PeerId(10), id: 2): CodableEntry(data: Data())]
    )
}

private func valuesAccessors(_ message: EngineMessage, account: PeerId) -> Fields {
    var result: Fields = [:]
    result["ids"] = [message.stableId, message.stableVersion, message.id.peerId.toInt64(), message.id.id, valuesOptional(message.globallyUniqueId), valuesOptional(message.groupingKey), valuesOptional(message.groupInfo?.stableId), valuesOptional(message.threadId), message.timestamp] as [Any]
    result["flags"] = [message.flags.rawValue, message.tags.rawValue, message.globalTags.rawValue, message.localTags.rawValue, message.customTags.map { Array($0.makeData()) }] as [Any]
    result["content"] = [valuesOptional(message.forwardInfo?.date), valuesOptional(message.author?.id.toInt64()), message.text, message.richText == nil, message.attributes.count, message.media.map { String(describing: type(of: $0)) }, message.engineMedia.count] as [Any]
    var peerKeys: [Int64] = []
    for (id, _) in message.peers {
        peerKeys.append(id.toInt64())
    }
    var associatedKeys: [Int32] = []
    for (id, _) in message.associatedMessages {
        associatedKeys.append(id.id)
    }
    result["related"] = [peerKeys, message.enginePeers.keys.map { $0.toInt64() }, associatedKeys, message.associatedMessageIds.map { $0.id }, message.associatedMedia.keys.map { $0.id }, valuesOptional(message.associatedThreadInfo?.title), message.associatedStories.keys.map { $0.id }, message.index.timestamp, message.index.id.id] as [Any]
    let reactions: Any = message.effectiveReactions(isTags: false).map { $0.map { reaction -> Any in [String(describing: reaction.value), reaction.count] as [Any] } } ?? NSNull() as Any
    result["derived"] = [message.containsSecretMedia, reactions, message.areReactionsTags(accountPeerId: account), message.areReactionsTags(accountPeerId: message.id.peerId), valuesOptional(message.textEntitiesAttribute?.entities.count), message.adAttribute == nil, message.effectivelyIncoming(account), message.effectivelyIncoming(message.id.peerId), valuesOptional(message.pendingProcessingAttribute?.approximateCompletionTime), valuesOptional(message.scheduleTime), valuesOptional(message.scheduleRepeatPeriod), valuesOptional(message.editedTime), valuesOptional(message.sourceAuthorInfo?.originalAuthorName)] as [Any]
    return result
}

func observeLinkedMsglastValues(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    switch input["do"] as! String {
    case "areas":
        return (input["areas"] as! [Fields]).map { fields -> [Any] in
            let area = valuesArea(fields)
            let encoder = PostboxEncoder()
            encoder.encode(area, forKey: "a")
            let data = encoder.makeData()
            let decoded = valuesDecode(data)
            return [Array(data), valuesDescribe(decoded), decoded == area] as [Any]
        }
    case "decode":
        return (input["records"] as! [[NSNumber]]).map { record in
            valuesDescribe(valuesDecode(Data(record.map { $0.uint8Value })))
        }
    default:
        let base = valuesMessage([])
        let variants = input["variants"] as! [[String]]
        return [
            "base": valuesAccessors(base, account: PeerId(1000)),
            "variants": variants.map { names -> [Any] in
                let other = valuesMessage(Set(names))
                return [base == other, other == base] as [Any]
            },
            "derived": variants.map { names -> Any in
                valuesAccessors(valuesMessage(Set(names)), account: PeerId(1000))["derived"]!
            },
            "wrapped": EngineMessage(base._asMessage()) == base,
            "topic": EngineMessage.newTopicThreadId,
        ] as Fields
    }
}
#endif
