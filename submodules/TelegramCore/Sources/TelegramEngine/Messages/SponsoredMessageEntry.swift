import Foundation
import Postbox
internal import TelegramApi

/// A sponsored message as parsed from `sponsoredMessage`, and as stored: a channel's ads keep it in
/// `AdMessagesHistoryContextImpl.CachedState` (as `CachedMessage`, whose Codable form this is, unchanged), a News feed's
/// in its own cache. A channel shows it as an ad in the chat (`toMessage(peerId:transaction:)`), a feed as a post of
/// its sponsor (`toFeedMessage(index:)`).
final class SponsoredMessageEntry: Equatable, Codable {
    enum CodingKeys: String, CodingKey {
        case opaqueId
        case messageType
        case title
        case text
        case textEntities
        case media
        case contentMedia
        case color
        case backgroundEmojiId
        case url
        case buttonText
        case sponsorInfo
        case additionalInfo
        case canReport
        case minDisplayDuration
        case maxDisplayDuration
    }
    
    enum MessageType: Int32, Codable {
        case sponsored = 0
        case recommended = 1
    }
    
    public let opaqueId: Data
    public let messageType: MessageType
    public let title: String
    public let text: String
    public let textEntities: [MessageTextEntity]
    public let media: [Media]
    public let contentMedia: [Media]
    public let color: PeerNameColor?
    public let backgroundEmojiId: Int64?
    public let url: String
    public let buttonText: String
    public let sponsorInfo: String?
    public let additionalInfo: String?
    public let canReport: Bool
    public let minDisplayDuration: Int32?
    public let maxDisplayDuration: Int32?
    
    public init(
        opaqueId: Data,
        messageType: MessageType,
        title: String,
        text: String,
        textEntities: [MessageTextEntity],
        media: [Media],
        contentMedia: [Media],
        color: PeerNameColor?,
        backgroundEmojiId: Int64?,
        url: String,
        buttonText: String,
        sponsorInfo: String?,
        additionalInfo: String?,
        canReport: Bool,
        minDisplayDuration: Int32?,
        maxDisplayDuration: Int32?
    ) {
        self.opaqueId = opaqueId
        self.messageType = messageType
        self.title = title
        self.text = text
        self.textEntities = textEntities
        self.media = media
        self.contentMedia = contentMedia
        self.color = color
        self.backgroundEmojiId = backgroundEmojiId
        self.url = url
        self.buttonText = buttonText
        self.sponsorInfo = sponsorInfo
        self.additionalInfo = additionalInfo
        self.canReport = canReport
        self.minDisplayDuration = minDisplayDuration
        self.maxDisplayDuration = maxDisplayDuration
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        self.opaqueId = try container.decode(Data.self, forKey: .opaqueId)
        
        if let messageType = try container.decodeIfPresent(Int32.self, forKey: .messageType) {
            self.messageType = MessageType(rawValue: messageType) ?? .sponsored
        } else {
            self.messageType = .sponsored
        }
        
        self.title = try container.decode(String.self, forKey: .title)
        self.text = try container.decode(String.self, forKey: .text)
        self.textEntities = try container.decode([MessageTextEntity].self, forKey: .textEntities)

        let mediaData = try container.decode([Data].self, forKey: .media)
        self.media = mediaData.compactMap { data -> Media? in
            return PostboxDecoder(buffer: MemoryBuffer(data: data)).decodeRootObject() as? Media
        }
        
        let contentMediaData = try container.decode([Data].self, forKey: .contentMedia)
        self.contentMedia = contentMediaData.compactMap { data -> Media? in
            return PostboxDecoder(buffer: MemoryBuffer(data: data)).decodeRootObject() as? Media
        }
        
        self.color = try container.decodeIfPresent(Int32.self, forKey: .color).flatMap { PeerNameColor(rawValue: $0) }
        self.backgroundEmojiId = try container.decodeIfPresent(Int64.self, forKey: .backgroundEmojiId)

        self.url = try container.decode(String.self, forKey: .url)
        self.buttonText = try container.decode(String.self, forKey: .buttonText)
        
        self.sponsorInfo = try container.decodeIfPresent(String.self, forKey: .sponsorInfo)
        self.additionalInfo = try container.decodeIfPresent(String.self, forKey: .additionalInfo)
        
        self.canReport = try container.decodeIfPresent(Bool.self, forKey: .canReport) ?? false
        
        self.minDisplayDuration = try container.decodeIfPresent(Int32.self, forKey: .minDisplayDuration)
        self.maxDisplayDuration = try container.decodeIfPresent(Int32.self, forKey: .maxDisplayDuration)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        try container.encode(self.opaqueId, forKey: .opaqueId)
        try container.encode(self.messageType.rawValue, forKey: .messageType)
        try container.encode(self.title, forKey: .title)
        try container.encode(self.text, forKey: .text)
        try container.encode(self.textEntities, forKey: .textEntities)

        let mediaData = self.media.map { media -> Data in
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(media)
            return encoder.makeData()
        }
        try container.encode(mediaData, forKey: .media)
        
        let contentMediaData = self.contentMedia.map { media -> Data in
            let encoder = PostboxEncoder()
            encoder.encodeRootObject(media)
            return encoder.makeData()
        }
        try container.encode(contentMediaData, forKey: .contentMedia)

        try container.encodeIfPresent(self.color?.rawValue, forKey: .color)
        try container.encodeIfPresent(self.backgroundEmojiId, forKey: .backgroundEmojiId)
        
        try container.encode(self.url, forKey: .url)
        try container.encode(self.buttonText, forKey: .buttonText)
        
        try container.encodeIfPresent(self.sponsorInfo, forKey: .sponsorInfo)
        try container.encodeIfPresent(self.additionalInfo, forKey: .additionalInfo)
        
        try container.encode(self.canReport, forKey: .canReport)
        
        try container.encodeIfPresent(self.minDisplayDuration, forKey: .minDisplayDuration)
        try container.encodeIfPresent(self.maxDisplayDuration, forKey: .maxDisplayDuration)
    }

    public static func ==(lhs: SponsoredMessageEntry, rhs: SponsoredMessageEntry) -> Bool {
        if lhs.opaqueId != rhs.opaqueId {
            return false
        }
        if lhs.messageType != rhs.messageType {
            return false
        }
        if lhs.title != rhs.title {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.textEntities != rhs.textEntities {
            return false
        }
        if lhs.media.count != rhs.media.count {
            return false
        }
        for i in 0 ..< lhs.media.count {
            if !lhs.media[i].isEqual(to: rhs.media[i]) {
                return false
            }
        }
        if lhs.contentMedia.count != rhs.contentMedia.count {
            return false
        }
        for i in 0 ..< lhs.contentMedia.count {
            if !lhs.contentMedia[i].isEqual(to: rhs.contentMedia[i]) {
                return false
            }
        }
        if lhs.url != rhs.url {
            return false
        }
        if lhs.buttonText != rhs.buttonText {
            return false
        }
        if lhs.sponsorInfo != rhs.sponsorInfo {
            return false
        }
        if lhs.additionalInfo != rhs.additionalInfo {
            return false
        }
        if lhs.canReport != rhs.canReport {
            return false
        }
        if lhs.minDisplayDuration != rhs.minDisplayDuration {
            return false
        }
        if lhs.maxDisplayDuration != rhs.maxDisplayDuration {
            return false
        }
        return true
    }

    func toMessage(peerId: PeerId, transaction: Transaction) -> Message? {
        var attributes: [MessageAttribute] = []

        let mappedMessageType: AdMessageAttribute.MessageType
        switch self.messageType {
        case .sponsored:
            mappedMessageType = .sponsored
        case .recommended:
            mappedMessageType = .recommended
        }
        let adAttribute = AdMessageAttribute(
            opaqueId: self.opaqueId,
            messageType: mappedMessageType,
            url: self.url,
            buttonText: self.buttonText,
            sponsorInfo: self.sponsorInfo,
            additionalInfo: self.additionalInfo,
            canReport: self.canReport,
            hasContentMedia: !self.contentMedia.isEmpty,
            minDisplayDuration: self.minDisplayDuration,
            maxDisplayDuration: self.maxDisplayDuration
        )
        attributes.append(adAttribute)
        if !self.textEntities.isEmpty {
            let entitiesAttribute = TextEntitiesMessageAttribute(entities: self.textEntities)
            attributes.append(entitiesAttribute)
        }

        var messagePeers = SimpleDictionary<PeerId, Peer>()

        if let peer = transaction.getPeer(peerId) {
            messagePeers[peer.id] = peer
        }
        
        let author: Peer = self.sponsorPeer(photo: [])
        messagePeers[author.id] = author
        
        let messageHash = (self.text.hashValue &+ 31 &* peerId.hashValue) &* 31 &+ author.id.hashValue
        let messageStableVersion = UInt32(bitPattern: Int32(truncatingIfNeeded: messageHash))
        
        return Message(
            stableId: 0,
            stableVersion: messageStableVersion,
            id: MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: 0),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: Int32.max - 1,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: author,
            text: self.text,
            attributes: attributes,
            media: !self.contentMedia.isEmpty ? self.contentMedia : self.media,
            peers: messagePeers,
            associatedMessages: SimpleDictionary<MessageId, Message>(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }
}

/// The sponsor a feed's ad is a post of: one synthetic broadcast channel, as the chat's ads have.
let feedSponsorPeerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))

extension SponsoredMessageEntry {
    /// The ad's sponsor as a broadcast channel: its title and colours, with `photo` as its picture.
    func sponsorPeer(photo: [TelegramMediaImageRepresentation]) -> TelegramChannel {
        return TelegramChannel(
            id: feedSponsorPeerId,
            accessHash: nil,
            title: self.title,
            username: nil,
            photo: photo,
            creationDate: 0,
            version: 0,
            participationStatus: .left,
            info: .broadcast(TelegramChannelBroadcastInfo(flags: [])),
            flags: [],
            restrictionInfo: nil,
            adminRights: nil,
            bannedRights: nil,
            defaultBannedRights: nil,
            usernames: [],
            storiesHidden: nil,
            nameColor: self.color ?? .blue,
            backgroundEmojiId: self.backgroundEmojiId,
            profileColor: nil,
            profileBackgroundEmojiId: nil,
            emojiStatus: nil,
            approximateBoostLevel: nil,
            subscriptionUntilDate: nil,
            verificationIconFileId: nil,
            sendPaidMessageStars: nil,
            linkedMonoforumId: nil
        )
    }

    /// The ad as a News feed shows it: a post of its sponsor (`sponsorPeer`), the ad's `photo` as the sponsor's
    /// picture and its `media` as the post's. `index`, its place in the answer, gives each ad of an answer its own id:
    /// News keeps per-message state (spoiler reveals, the expanded bubble's caches) and two ads can be on screen at once.
    func toFeedMessage(index: Int) -> Message {
        var attributes: [MessageAttribute] = []
        let mappedMessageType: AdMessageAttribute.MessageType
        switch self.messageType {
        case .sponsored:
            mappedMessageType = .sponsored
        case .recommended:
            mappedMessageType = .recommended
        }
        attributes.append(AdMessageAttribute(
            opaqueId: self.opaqueId,
            messageType: mappedMessageType,
            url: self.url,
            buttonText: self.buttonText,
            sponsorInfo: self.sponsorInfo,
            additionalInfo: self.additionalInfo,
            canReport: self.canReport,
            hasContentMedia: !self.contentMedia.isEmpty,
            minDisplayDuration: self.minDisplayDuration,
            maxDisplayDuration: self.maxDisplayDuration
        ))
        if !self.textEntities.isEmpty {
            attributes.append(TextEntitiesMessageAttribute(entities: self.textEntities))
        }
        let photo = self.media.lazy.compactMap { $0 as? TelegramMediaImage }.first?.representations ?? []
        let author = self.sponsorPeer(photo: photo)
        var messagePeers = SimpleDictionary<PeerId, Peer>()
        messagePeers[author.id] = author
        let messageHash = (self.text.hashValue &+ 31 &* self.opaqueId.hashValue) &* 31 &+ index
        return Message(
            stableId: 0,
            stableVersion: UInt32(bitPattern: Int32(truncatingIfNeeded: messageHash)),
            id: MessageId(peerId: feedSponsorPeerId, namespace: Namespaces.Message.Local, id: Int32(index) + 1),
            globallyUniqueId: nil,
            groupingKey: nil,
            groupInfo: nil,
            threadId: nil,
            timestamp: Int32.max - 1,
            flags: [.Incoming],
            tags: [],
            globalTags: [],
            localTags: [],
            customTags: [],
            forwardInfo: nil,
            author: author,
            text: self.text,
            attributes: attributes,
            media: self.contentMedia,
            peers: messagePeers,
            associatedMessages: SimpleDictionary<MessageId, Message>(),
            associatedMessageIds: [],
            associatedMedia: [:],
            associatedThreadInfo: nil,
            associatedStories: [:]
        )
    }
}

/// The sponsored messages of a `messages.sponsoredMessages` answer, in order (a channel's or a News feed's).
/// `mediaPeerId`: the peer the content media is parsed for (the channel; a feed's sponsor, `feedSponsorPeerId`).
func sponsoredMessageEntries(_ messages: [Api.SponsoredMessage], mediaPeerId: PeerId) -> [SponsoredMessageEntry] {
    var parsedMessages: [SponsoredMessageEntry] = []

    for message in messages {
        switch message {
        case let .sponsoredMessage(sponsoredMessageData):
            let (flags, randomId, url, title, message, entities, apiPhoto, media, color, buttonText, sponsorInfo, additionalInfo, minDisplayDuration, maxDisplayDuration) = (sponsoredMessageData.flags, sponsoredMessageData.randomId, sponsoredMessageData.url, sponsoredMessageData.title, sponsoredMessageData.message, sponsoredMessageData.entities, sponsoredMessageData.photo, sponsoredMessageData.media, sponsoredMessageData.color, sponsoredMessageData.buttonText, sponsoredMessageData.sponsorInfo, sponsoredMessageData.additionalInfo, sponsoredMessageData.minDisplayDuration, sponsoredMessageData.maxDisplayDuration)
            var parsedEntities: [MessageTextEntity] = []
            if let entities = entities {
                parsedEntities = messageTextEntitiesFromApiEntities(entities)
            }
            
            let isRecommended = (flags & (1 << 5)) != 0
            let canReport = (flags & (1 << 12)) != 0
            
            var nameColorIndex: Int32?
            var backgroundEmojiId: Int64?
            if let color {
                switch color {
                case let .peerColor(peerColorData):
                    let (color, backgroundEmojiIdValue) = (peerColorData.color, peerColorData.backgroundEmojiId)
                    nameColorIndex = color
                    backgroundEmojiId = backgroundEmojiIdValue
                default:
                    break
                }
            }
            
            let photo = apiPhoto.flatMap { telegramMediaImageFromApiPhoto($0) }
            let contentMedia = textMediaAndExpirationTimerFromApiMedia(media, mediaPeerId).media
            
            parsedMessages.append(SponsoredMessageEntry(
                opaqueId: randomId.makeData(),
                messageType: isRecommended ? .recommended : .sponsored,
                title: title,
                text: message,
                textEntities: parsedEntities,
                media: photo.flatMap { [$0] } ?? [],
                contentMedia: contentMedia.flatMap { [$0] } ?? [],
                color: nameColorIndex.flatMap { PeerNameColor(rawValue: $0) },
                backgroundEmojiId: backgroundEmojiId,
                url: url,
                buttonText: buttonText,
                sponsorInfo: sponsorInfo,
                additionalInfo: additionalInfo,
                canReport: canReport,
                minDisplayDuration: minDisplayDuration,
                maxDisplayDuration: maxDisplayDuration
            ))
        }
    }
    return parsedMessages
}
