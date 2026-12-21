import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives


public enum ChatContextResultMessage: PostboxCoding, Equatable, Codable {
    enum CodingKeys: String, CodingKey {
        case data
    }
    
    case auto(caption: String, entities: TextEntitiesMessageAttribute?, replyMarkup: ReplyMarkupMessageAttribute?)
    case text(text: String, entities: TextEntitiesMessageAttribute?, richText: RichTextMessageAttribute?, disableUrlPreview: Bool, previewParameters: WebpagePreviewMessageAttribute?, replyMarkup: ReplyMarkupMessageAttribute?)
    case mapLocation(media: TelegramMediaMap, replyMarkup: ReplyMarkupMessageAttribute?)
    case contact(media: TelegramMediaContact, replyMarkup: ReplyMarkupMessageAttribute?)
    case invoice(media: TelegramMediaInvoice, replyMarkup: ReplyMarkupMessageAttribute?)
    case webpage(text: String, entities: TextEntitiesMessageAttribute?, url: String, previewParameters: WebpagePreviewMessageAttribute?, replyMarkup: ReplyMarkupMessageAttribute?)
    /// A widget result (widget-sandbox v0.2, sdk-v1 §2.16): the widget with the result's state and no flags (a result is
    /// not a message), and the message's text.
    case widget(media: TelegramMediaWidget, caption: String, entities: TextEntitiesMessageAttribute?, replyMarkup: ReplyMarkupMessageAttribute?)
    
    public init(decoder: PostboxDecoder) {
        switch decoder.decodeInt32ForKey("_v", orElse: 0) {
        case 0:
            self = .auto(caption: decoder.decodeStringForKey("c", orElse: ""), entities: decoder.decodeObjectForKey("e") as? TextEntitiesMessageAttribute, replyMarkup: decoder.decodeObjectForKey("m") as? ReplyMarkupMessageAttribute)
        case 1:
            self = .text(text: decoder.decodeStringForKey("t", orElse: ""), entities: decoder.decodeObjectForKey("e") as? TextEntitiesMessageAttribute, richText: decoder.decodeObjectForKey("rt", decoder: { RichTextMessageAttribute(decoder: $0) }) as? RichTextMessageAttribute, disableUrlPreview: decoder.decodeInt32ForKey("du", orElse: 0) != 0, previewParameters: decoder.decodeObjectForKey("prp") as? WebpagePreviewMessageAttribute, replyMarkup: decoder.decodeObjectForKey("m") as? ReplyMarkupMessageAttribute)
        case 2:
            self = .mapLocation(media: decoder.decodeObjectForKey("l") as! TelegramMediaMap, replyMarkup: decoder.decodeObjectForKey("m") as? ReplyMarkupMessageAttribute)
        case 3:
            self = .contact(media: decoder.decodeObjectForKey("c") as! TelegramMediaContact, replyMarkup: decoder.decodeObjectForKey("m") as? ReplyMarkupMessageAttribute)
        case 4:
            self = .invoice(media: decoder.decodeObjectForKey("i") as! TelegramMediaInvoice, replyMarkup: decoder.decodeObjectForKey("m") as? ReplyMarkupMessageAttribute)
        case 5:
            self = .webpage(text: decoder.decodeStringForKey("t", orElse: ""), entities: decoder.decodeObjectForKey("e") as? TextEntitiesMessageAttribute, url: decoder.decodeStringForKey("url", orElse: ""), previewParameters: decoder.decodeObjectForKey("prp") as? WebpagePreviewMessageAttribute, replyMarkup: decoder.decodeObjectForKey("m") as? ReplyMarkupMessageAttribute)
        case 6:
            let caption = decoder.decodeStringForKey("c", orElse: "")
            let entities = decoder.decodeObjectForKey("e", decoder: { TextEntitiesMessageAttribute(decoder: $0) }) as? TextEntitiesMessageAttribute
            let replyMarkup = decoder.decodeObjectForKey("m", decoder: { ReplyMarkupMessageAttribute(decoder: $0) }) as? ReplyMarkupMessageAttribute
            if let media = decoder.decodeObjectForKey("w", decoder: { TelegramMediaWidget(decoder: $0) }) as? TelegramMediaWidget {
                self = .widget(media: media.withUpdatedCaptionInversion(media.invertMedia || decoder.decodeInt32ForKey("im", orElse: 0) != 0), caption: caption, entities: entities, replyMarkup: replyMarkup)
            } else {
                self = .auto(caption: caption, entities: entities, replyMarkup: replyMarkup)
            }
        default:
            self = .auto(caption: "", entities: nil, replyMarkup: nil)
        }
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        switch self {
        case let .auto(caption, entities, replyMarkup):
            encoder.encodeInt32(0, forKey: "_v")
            encoder.encodeString(caption, forKey: "c")
            if let entities = entities {
                encoder.encodeObject(entities, forKey: "e")
            } else {
                encoder.encodeNil(forKey: "e")
            }
            if let replyMarkup = replyMarkup {
                encoder.encodeObject(replyMarkup, forKey: "m")
            } else {
                encoder.encodeNil(forKey: "m")
            }
        case let .text(text, entities, richText, disableUrlPreview, previewParameters, replyMarkup):
            encoder.encodeInt32(1, forKey: "_v")
            encoder.encodeString(text, forKey: "t")
            if let entities = entities {
                encoder.encodeObject(entities, forKey: "e")
            } else {
                encoder.encodeNil(forKey: "e")
            }
            if let richText {
                encoder.encodeObject(richText, forKey: "rt")
            } else {
                encoder.encodeNil(forKey: "rt")
            }
            encoder.encodeInt32(disableUrlPreview ? 1 : 0, forKey: "du")
            if let previewParameters = previewParameters {
                encoder.encodeObject(previewParameters, forKey: "prp")
            } else {
                encoder.encodeNil(forKey: "prp")
            }
            if let replyMarkup = replyMarkup {
                encoder.encodeObject(replyMarkup, forKey: "m")
            } else {
                encoder.encodeNil(forKey: "m")
            }
        case let .mapLocation(media, replyMarkup):
            encoder.encodeInt32(2, forKey: "_v")
            encoder.encodeObject(media, forKey: "l")
            if let replyMarkup = replyMarkup {
                encoder.encodeObject(replyMarkup, forKey: "m")
            } else {
                encoder.encodeNil(forKey: "m")
            }
        case let .contact(media, replyMarkup):
            encoder.encodeInt32(3, forKey: "_v")
            encoder.encodeObject(media, forKey: "c")
            if let replyMarkup = replyMarkup {
                encoder.encodeObject(replyMarkup, forKey: "m")
            } else {
                encoder.encodeNil(forKey: "m")
            }
        case let .invoice(media, replyMarkup):
            encoder.encodeInt32(4, forKey: "_v")
            encoder.encodeObject(media, forKey: "i")
            if let replyMarkup = replyMarkup {
                encoder.encodeObject(replyMarkup, forKey: "m")
            } else {
                encoder.encodeNil(forKey: "m")
            }
        case let .webpage(text, entities, url, previewParameters, replyMarkup):
            encoder.encodeInt32(5, forKey: "_v")
            encoder.encodeString(text, forKey: "t")
            if let entities = entities {
                encoder.encodeObject(entities, forKey: "e")
            } else {
                encoder.encodeNil(forKey: "e")
            }
            encoder.encodeString(url, forKey: "url")
            if let previewParameters = previewParameters {
                encoder.encodeObject(previewParameters, forKey: "prp")
            } else {
                encoder.encodeNil(forKey: "prp")
            }
            if let replyMarkup = replyMarkup {
                encoder.encodeObject(replyMarkup, forKey: "m")
            } else {
                encoder.encodeNil(forKey: "m")
            }
        case let .widget(media, caption, entities, replyMarkup):
            encoder.encodeInt32(6, forKey: "_v")
            encoder.encodeObject(media, forKey: "w")
            encoder.encodeString(caption, forKey: "c")
            encoder.encodeInt32(media.invertMedia ? 1 : 0, forKey: "im")
            if let entities = entities {
                encoder.encodeObject(entities, forKey: "e")
            } else {
                encoder.encodeNil(forKey: "e")
            }
            if let replyMarkup = replyMarkup {
                encoder.encodeObject(replyMarkup, forKey: "m")
            } else {
                encoder.encodeNil(forKey: "m")
            }
        }
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let data = try container.decode(Data.self, forKey: .data)
        let postboxDecoder = PostboxDecoder(buffer: MemoryBuffer(data: data))
        self = ChatContextResultMessage(decoder: postboxDecoder)
    }
    
    public func encode(to encoder: Encoder) throws {
        let postboxEncoder = PostboxEncoder()
        self.encode(postboxEncoder)
        
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(postboxEncoder.makeData(), forKey: .data)
    }
    
    public static func ==(lhs: ChatContextResultMessage, rhs: ChatContextResultMessage) -> Bool {
        switch lhs {
        case let .auto(lhsCaption, lhsEntities, lhsReplyMarkup):
            if case let .auto(rhsCaption, rhsEntities, rhsReplyMarkup) = rhs {
                if lhsCaption != rhsCaption {
                    return false
                }
                if lhsEntities != rhsEntities {
                    return false
                }
                if lhsReplyMarkup != rhsReplyMarkup {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .text(lhsText, lhsEntities, lhsRichText, lhsDisableUrlPreview, lhsPreviewParameters, lhsReplyMarkup):
            if case let .text(rhsText, rhsEntities, rhsRichText, rhsDisableUrlPreview, rhsPreviewParameters, rhsReplyMarkup) = rhs {
                if lhsText != rhsText {
                    return false
                }
                if lhsEntities != rhsEntities {
                    return false
                }
                if lhsRichText != rhsRichText {
                    return false
                }
                if lhsDisableUrlPreview != rhsDisableUrlPreview {
                    return false
                }
                if lhsPreviewParameters != rhsPreviewParameters {
                    return false
                }
                if lhsReplyMarkup != rhsReplyMarkup {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .mapLocation(lhsMedia, lhsReplyMarkup):
            if case let .mapLocation(rhsMedia, rhsReplyMarkup) = rhs {
                if !lhsMedia.isEqual(to: rhsMedia) {
                    return false
                }
                if lhsReplyMarkup != rhsReplyMarkup {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .contact(lhsMedia, lhsReplyMarkup):
            if case let .contact(rhsMedia, rhsReplyMarkup) = rhs {
                if !lhsMedia.isEqual(to: rhsMedia) {
                    return false
                }
                if lhsReplyMarkup != rhsReplyMarkup {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .invoice(lhsMedia, lhsReplyMarkup):
            if case let .invoice(rhsMedia, rhsReplyMarkup) = rhs {
                if !lhsMedia.isEqual(to: rhsMedia) {
                    return false
                }
                if lhsReplyMarkup != rhsReplyMarkup {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .webpage(lhsText, lhsEntities, lhsUrl, lhsPreviewParameters, lhsReplyMarkup):
            if case let .webpage(rhsText, rhsEntities, rhsUrl, rhsPreviewParameters, rhsReplyMarkup) = rhs {
                if lhsText != rhsText {
                    return false
                }
                if lhsEntities != rhsEntities {
                    return false
                }
                if lhsUrl != rhsUrl {
                    return false
                }
                if lhsPreviewParameters != rhsPreviewParameters {
                    return false
                }
                if lhsReplyMarkup != rhsReplyMarkup {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .widget(lhsMedia, lhsCaption, lhsEntities, lhsReplyMarkup):
            if case let .widget(rhsMedia, rhsCaption, rhsEntities, rhsReplyMarkup) = rhs {
                if !lhsMedia.isEqual(to: rhsMedia) {
                    return false
                }
                if lhsCaption != rhsCaption {
                    return false
                }
                if lhsEntities != rhsEntities {
                    return false
                }
                if lhsReplyMarkup != rhsReplyMarkup {
                    return false
                }
                return true
            } else {
                return false
            }
        }
    }
}

public enum ChatContextResultDecodingError: Error {
    case generic
}

public enum ChatContextResult: Equatable, Codable {
    enum CodingKeys: String, CodingKey {
        case externalReference
        case internalReference
    }
    
    public struct ExternalReference: Equatable, Codable {
        public let queryId: Int64
        public let id: String
        public let type: String
        public let title: String?
        public let description: String?
        public let url: String?
        public let content: TelegramMediaWebFile?
        public let thumbnail: TelegramMediaWebFile?
        public let message: ChatContextResultMessage
        
        public init(
            queryId: Int64,
            id: String,
            type: String,
            title: String?,
            description: String?,
            url: String?,
            content: TelegramMediaWebFile?,
            thumbnail: TelegramMediaWebFile?,
            message: ChatContextResultMessage
        ) {
            self.queryId = queryId
            self.id = id
            self.type = type
            self.title = title
            self.description = description
            self.url = url
            self.content = content
            self.thumbnail = thumbnail
            self.message = message
        }
    }
    
    public struct InternalReference: Equatable, Codable {
        public let queryId: Int64
        public let id: String
        public let type: String
        public let title: String?
        public let description: String?
        public let image: TelegramMediaImage?
        public let file: TelegramMediaFile?
        public let message: ChatContextResultMessage
        
        public init(
            queryId: Int64,
            id: String,
            type: String,
            title: String?,
            description: String?,
            image: TelegramMediaImage?,
            file: TelegramMediaFile?,
            message: ChatContextResultMessage
        ) {
            self.queryId = queryId
            self.id = id
            self.type = type
            self.title = title
            self.description = description
            self.image = image
            self.file = file
            self.message = message
        }
    }
    
    case externalReference(ExternalReference)
    case internalReference(InternalReference)
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        if let externalReference = try? container.decode(ExternalReference.self, forKey: .externalReference) {
            self = .externalReference(externalReference)
        } else if let internalReference = try? container.decode(InternalReference.self, forKey: .internalReference) {
            self = .internalReference(internalReference)
        } else {
            throw ChatContextResultDecodingError.generic
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .internalReference(internalReference):
            try container.encode(internalReference, forKey: .internalReference)
        case let .externalReference(externalReference):
            try container.encode(externalReference, forKey: .externalReference)
        }
    }

    public var queryId: Int64 {
        switch self {
            case let .externalReference(externalReference):
                return externalReference.queryId
            case let .internalReference(internalReference):
                return internalReference.queryId
        }
    }
    
    public var id: String {
        switch self {
            case let .externalReference(externalReference):
                return externalReference.id
            case let .internalReference(internalReference):
                return internalReference.id
        }
    }
    
    public var type: String {
        switch self {
            case let .externalReference(externalReference):
                return externalReference.type
            case let .internalReference(internalReference):
                return internalReference.type
        }
    }
    
    public var title: String? {
        switch self {
            case let .externalReference(externalReference):
                return externalReference.title
            case let .internalReference(internalReference):
                return internalReference.title
        }
    }
    
    public var description: String? {
        switch self {
            case let .externalReference(externalReference):
                return externalReference.description
            case let .internalReference(internalReference):
                return internalReference.description
        }
    }
    
    public var message: ChatContextResultMessage {
        switch self {
            case let .externalReference(externalReference):
                return externalReference.message
            case let .internalReference(internalReference):
                return internalReference.message
        }
    }
}

public enum ChatContextResultCollectionPresentation: Int32, Codable {
    case media
    case list
}

public struct ChatContextResultSwitchPeer: Equatable, Codable {
    public let text: String
    public let startParam: String
    
    public static func ==(lhs: ChatContextResultSwitchPeer, rhs: ChatContextResultSwitchPeer) -> Bool {
        return lhs.text == rhs.text && lhs.startParam == rhs.startParam
    }
}

public struct ChatContextResultWebView: Equatable, Codable {
    public let text: String
    public let url: String
    
    public static func ==(lhs: ChatContextResultWebView, rhs: ChatContextResultWebView) -> Bool {
        return lhs.text == rhs.text && lhs.url == rhs.url
    }
}

public final class ChatContextResultCollection: Equatable, Codable {
    public struct GeoPoint: Equatable, Codable {
        public let latitude: Double
        public let longitude: Double
        
        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }
    
    public let botId: PeerId
    public let peerId: PeerId
    public let query: String
    public let geoPoint: ChatContextResultCollection.GeoPoint?
    public let queryId: Int64
    public let nextOffset: String?
    public let presentation: ChatContextResultCollectionPresentation
    public let switchPeer: ChatContextResultSwitchPeer?
    public let webView: ChatContextResultWebView?
    public let results: [ChatContextResult]
    public let cacheTimeout: Int32
    
    public init(botId: PeerId, peerId: PeerId, query: String, geoPoint: ChatContextResultCollection.GeoPoint?, queryId: Int64, nextOffset: String?, presentation: ChatContextResultCollectionPresentation, switchPeer: ChatContextResultSwitchPeer?, webView: ChatContextResultWebView?, results: [ChatContextResult], cacheTimeout: Int32) {
        self.botId = botId
        self.peerId = peerId
        self.query = query
        self.geoPoint = geoPoint
        self.queryId = queryId
        self.nextOffset = nextOffset
        self.presentation = presentation
        self.switchPeer = switchPeer
        self.webView = webView
        self.results = results
        self.cacheTimeout = cacheTimeout
    }
    
    public static func ==(lhs: ChatContextResultCollection, rhs: ChatContextResultCollection) -> Bool {
        if lhs.botId != rhs.botId {
            return false
        }
        if lhs.peerId != rhs.peerId {
            return false
        }
        if lhs.queryId != rhs.queryId {
            return false
        }
        if lhs.query != rhs.query {
            return false
        }
        if lhs.geoPoint != rhs.geoPoint {
            return false
        }
        if lhs.nextOffset != rhs.nextOffset {
            return false
        }
        if lhs.presentation != rhs.presentation {
            return false
        }
        if lhs.switchPeer != rhs.switchPeer {
            return false
        }
        if lhs.webView != rhs.webView {
            return false
        }
        if lhs.results != rhs.results {
            return false
        }
        if lhs.cacheTimeout != rhs.cacheTimeout {
            return false
        }
        return true
    }
}

extension ChatContextResultMessage {
    init(apiMessage: Api.BotInlineMessage) {
        switch apiMessage {
            case let .botInlineMessageMediaAuto(botInlineMessageMediaAutoData):
                let (_, message, entities, replyMarkup) = (botInlineMessageMediaAutoData.flags, botInlineMessageMediaAutoData.message, botInlineMessageMediaAutoData.entities, botInlineMessageMediaAutoData.replyMarkup)
                var parsedEntities: TextEntitiesMessageAttribute?
                if let entities = entities, !entities.isEmpty {
                    parsedEntities = TextEntitiesMessageAttribute(entities: messageTextEntitiesFromApiEntities(entities))
                }
                var parsedReplyMarkup: ReplyMarkupMessageAttribute?
                if let replyMarkup = replyMarkup {
                    parsedReplyMarkup = ReplyMarkupMessageAttribute(apiMarkup: replyMarkup)
                }
                self = .auto(caption: message, entities: parsedEntities, replyMarkup: parsedReplyMarkup)
            case let .botInlineMessageText(botInlineMessageTextData):
                let (flags, message, entities, replyMarkup) = (botInlineMessageTextData.flags, botInlineMessageTextData.message, botInlineMessageTextData.entities, botInlineMessageTextData.replyMarkup)
                var parsedEntities: TextEntitiesMessageAttribute?
                if let entities = entities, !entities.isEmpty {
                    parsedEntities = TextEntitiesMessageAttribute(entities: messageTextEntitiesFromApiEntities(entities))
                }
                var parsedReplyMarkup: ReplyMarkupMessageAttribute?
                if let replyMarkup = replyMarkup {
                    parsedReplyMarkup = ReplyMarkupMessageAttribute(apiMarkup: replyMarkup)
                }
                let leadingPreview = (flags & (1 << 3)) != 0
                self = .text(text: message, entities: parsedEntities, richText: nil, disableUrlPreview: (flags & (1 << 0)) != 0, previewParameters: WebpagePreviewMessageAttribute(
                    leadingPreview: leadingPreview,
                    forceLargeMedia: nil,
                    isManuallyAdded: false,
                    isSafe: false
                ), replyMarkup: parsedReplyMarkup)
            case let .botInlineMessageRichMessage(botInlineMessageRichMessage):
                var parsedReplyMarkup: ReplyMarkupMessageAttribute?
                if let replyMarkup = botInlineMessageRichMessage.replyMarkup {
                    parsedReplyMarkup = ReplyMarkupMessageAttribute(apiMarkup: replyMarkup)
                }
                self = .text(text: "", entities: nil, richText: RichTextMessageAttribute(apiRichMessage: botInlineMessageRichMessage.richMessage), disableUrlPreview: false, previewParameters: nil, replyMarkup: parsedReplyMarkup)
            case let .botInlineMessageMediaGeo(botInlineMessageMediaGeoData):
                let (_, geo, heading, period, proximityNotificationRadius, replyMarkup) = (botInlineMessageMediaGeoData.flags, botInlineMessageMediaGeoData.geo, botInlineMessageMediaGeoData.heading, botInlineMessageMediaGeoData.period, botInlineMessageMediaGeoData.proximityNotificationRadius, botInlineMessageMediaGeoData.replyMarkup)
                let media = telegramMediaMapFromApiGeoPoint(geo, title: nil, address: nil, provider: nil, venueId: nil, venueType: nil, liveBroadcastingTimeout: period, liveProximityNotificationRadius: proximityNotificationRadius, heading: heading)
                var parsedReplyMarkup: ReplyMarkupMessageAttribute?
                if let replyMarkup = replyMarkup {
                    parsedReplyMarkup = ReplyMarkupMessageAttribute(apiMarkup: replyMarkup)
                }
                self = .mapLocation(media: media, replyMarkup: parsedReplyMarkup)
            case let .botInlineMessageMediaVenue(botInlineMessageMediaVenueData):
                let (_, geo, title, address, provider, venueId, venueType, replyMarkup) = (botInlineMessageMediaVenueData.flags, botInlineMessageMediaVenueData.geo, botInlineMessageMediaVenueData.title, botInlineMessageMediaVenueData.address, botInlineMessageMediaVenueData.provider, botInlineMessageMediaVenueData.venueId, botInlineMessageMediaVenueData.venueType, botInlineMessageMediaVenueData.replyMarkup)
                let media = telegramMediaMapFromApiGeoPoint(geo, title: title, address: address, provider: provider, venueId: venueId, venueType: venueType, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil, heading: nil)
                var parsedReplyMarkup: ReplyMarkupMessageAttribute?
                if let replyMarkup = replyMarkup {
                    parsedReplyMarkup = ReplyMarkupMessageAttribute(apiMarkup: replyMarkup)
                }
                self = .mapLocation(media: media, replyMarkup: parsedReplyMarkup)
            case let .botInlineMessageMediaContact(botInlineMessageMediaContactData):
                let (_, phoneNumber, firstName, lastName, vcard, replyMarkup) = (botInlineMessageMediaContactData.flags, botInlineMessageMediaContactData.phoneNumber, botInlineMessageMediaContactData.firstName, botInlineMessageMediaContactData.lastName, botInlineMessageMediaContactData.vcard, botInlineMessageMediaContactData.replyMarkup)
                let media = TelegramMediaContact(firstName: firstName, lastName: lastName, phoneNumber: phoneNumber, peerId: nil, vCardData: vcard.isEmpty ? nil : vcard)
                var parsedReplyMarkup: ReplyMarkupMessageAttribute?
                if let replyMarkup = replyMarkup {
                    parsedReplyMarkup = ReplyMarkupMessageAttribute(apiMarkup: replyMarkup)
                }
                self = .contact(media: media, replyMarkup: parsedReplyMarkup)
            case let .botInlineMessageMediaInvoice(botInlineMessageMediaInvoiceData):
                let (flags, title, description, photo, currency, totalAmount, replyMarkup) = (botInlineMessageMediaInvoiceData.flags, botInlineMessageMediaInvoiceData.title, botInlineMessageMediaInvoiceData.description, botInlineMessageMediaInvoiceData.photo, botInlineMessageMediaInvoiceData.currency, botInlineMessageMediaInvoiceData.totalAmount, botInlineMessageMediaInvoiceData.replyMarkup)
                var parsedFlags = TelegramMediaInvoiceFlags()
                if (flags & (1 << 3)) != 0 {
                    parsedFlags.insert(.isTest)
                }
                if (flags & (1 << 1)) != 0 {
                    parsedFlags.insert(.shippingAddressRequested)
                }
                var parsedReplyMarkup: ReplyMarkupMessageAttribute?
                if let replyMarkup = replyMarkup {
                    parsedReplyMarkup = ReplyMarkupMessageAttribute(apiMarkup: replyMarkup)
                }
                self = .invoice(media: TelegramMediaInvoice(title: title, description: description, photo: photo.flatMap(TelegramMediaWebFile.init), receiptMessageId: nil, currency: currency, totalAmount: totalAmount, startParam: "", extendedMedia: nil, subscriptionPeriod: nil, flags: parsedFlags, version: TelegramMediaInvoice.lastVersion), replyMarkup: parsedReplyMarkup)
            case let .botInlineMessageMediaWebPage(botInlineMessageMediaWebPageData):
                let (flags, message, entities, url, replyMarkup) = (botInlineMessageMediaWebPageData.flags, botInlineMessageMediaWebPageData.message, botInlineMessageMediaWebPageData.entities, botInlineMessageMediaWebPageData.url, botInlineMessageMediaWebPageData.replyMarkup)
                var parsedReplyMarkup: ReplyMarkupMessageAttribute?
                if let replyMarkup = replyMarkup {
                    parsedReplyMarkup = ReplyMarkupMessageAttribute(apiMarkup: replyMarkup)
                }
            
                let leadingPreview = (flags & (1 << 3)) != 0
                var forceLargeMedia: Bool?
                if (flags & (1 << 4)) != 0 {
                    forceLargeMedia = true
                } else if (flags & (1 << 5)) != 0 {
                    forceLargeMedia = false
                }
                let isManuallyAdded = (flags & (1 << 7)) != 0
                let isSafe = (flags & (1 << 8)) != 0
            
                var parsedEntities: TextEntitiesMessageAttribute?
                if let entities = entities, !entities.isEmpty {
                    parsedEntities = TextEntitiesMessageAttribute(entities: messageTextEntitiesFromApiEntities(entities))
                }
                
                self = .webpage(
                    text: message,
                    entities: parsedEntities,
                    url: url,
                    previewParameters: WebpagePreviewMessageAttribute(
                        leadingPreview: leadingPreview,
                        forceLargeMedia: forceLargeMedia,
                        isManuallyAdded: isManuallyAdded,
                        isSafe: isSafe
                    ),
                    replyMarkup: parsedReplyMarkup
                )
            case let .botInlineMessageWidget(botInlineMessageWidgetData):
                // widget-sandbox v0.2 (sdk-v1 §2.16, tgw-format.md "Via the bot"): a result is not a message, so it has
                // no is_copy / can_query / background_query; the state is the bot's text, kept as its UTF-8 as a
                // message's widget keeps it (StoreMessage_Telegram), with the shared state's hash beside it.
                let media = TelegramMediaWidget(width: botInlineMessageWidgetData.width, height: botInlineMessageWidgetData.height, payload: botInlineMessageWidgetData.payload.makeData(), chatData: botInlineMessageWidgetData.chatData.map { Data($0.utf8) }, publicData: botInlineMessageWidgetData.publicData.map { Data($0.utf8) }, publicDataHash: botInlineMessageWidgetData.publicDataHash, widgetId: botInlineMessageWidgetData.widgetId, invertMedia: (botInlineMessageWidgetData.flags & (1 << 5)) != 0)
                var parsedEntities: TextEntitiesMessageAttribute?
                if let entities = botInlineMessageWidgetData.entities, !entities.isEmpty {
                    parsedEntities = TextEntitiesMessageAttribute(entities: messageTextEntitiesFromApiEntities(entities))
                }
                var parsedReplyMarkup: ReplyMarkupMessageAttribute?
                if let replyMarkup = botInlineMessageWidgetData.replyMarkup {
                    parsedReplyMarkup = ReplyMarkupMessageAttribute(apiMarkup: replyMarkup)
                }
                self = .widget(media: media, caption: botInlineMessageWidgetData.message, entities: parsedEntities, replyMarkup: parsedReplyMarkup)
        }
    }
}

extension ChatContextResult {
    init(apiResult: Api.BotInlineResult, queryId: Int64) {
        switch apiResult {
            case let .botInlineResult(botInlineResultData):
                let (_, id, type, title, description, url, thumb, content, sendMessage) = (botInlineResultData.flags, botInlineResultData.id, botInlineResultData.type, botInlineResultData.title, botInlineResultData.description, botInlineResultData.url, botInlineResultData.thumb, botInlineResultData.content, botInlineResultData.sendMessage)
                self = .externalReference(ChatContextResult.ExternalReference(queryId: queryId, id: id, type: type, title: title, description: description, url: url, content: content.flatMap(TelegramMediaWebFile.init), thumbnail: thumb.flatMap(TelegramMediaWebFile.init), message: ChatContextResultMessage(apiMessage: sendMessage)))
            case let .botInlineMediaResult(botInlineMediaResultData):
                let (_, id, type, photo, document, title, description, sendMessage) = (botInlineMediaResultData.flags, botInlineMediaResultData.id, botInlineMediaResultData.type, botInlineMediaResultData.photo, botInlineMediaResultData.document, botInlineMediaResultData.title, botInlineMediaResultData.description, botInlineMediaResultData.sendMessage)
                var image: TelegramMediaImage?
                var file: TelegramMediaFile?
                if let photo = photo, let parsedImage = telegramMediaImageFromApiPhoto(photo) {
                    image = parsedImage
                }
                if let document = document, let parsedFile = telegramMediaFileFromApiDocument(document, altDocuments: []) {
                    file = parsedFile
                }
                self = .internalReference(ChatContextResult.InternalReference(queryId: queryId, id: id, type: type, title: title, description: description, image: image, file: file, message: ChatContextResultMessage(apiMessage: sendMessage)))
        }
    }
}

extension ChatContextResultSwitchPeer {
    init(apiSwitchPeer: Api.InlineBotSwitchPM) {
        switch apiSwitchPeer {
            case let .inlineBotSwitchPM(inlineBotSwitchPMData):
                let (text, startParam) = (inlineBotSwitchPMData.text, inlineBotSwitchPMData.startParam)
                self.init(text: text, startParam: startParam)
        }
    }
}

extension ChatContextResultWebView {
    init(apiSwitchWebView: Api.InlineBotWebView) {
        switch apiSwitchWebView {
            case let .inlineBotWebView(inlineBotWebViewData):
                let (text, url) = (inlineBotWebViewData.text, inlineBotWebViewData.url)
                self.init(text: text, url: url)
        }
    }
}

extension ChatContextResultCollection {
    convenience init(apiResults: Api.messages.BotResults, botId: PeerId, peerId: PeerId, query: String, geoPoint: (Double, Double)?) {
        switch apiResults {
            case let .botResults(botResultsData):
                let (flags, queryId, nextOffset, switchPm, switchWebView, results, cacheTime, _) = (botResultsData.flags, botResultsData.queryId, botResultsData.nextOffset, botResultsData.switchPm, botResultsData.switchWebview, botResultsData.results, botResultsData.cacheTime, botResultsData.users)
                var switchPeer: ChatContextResultSwitchPeer?
                if let switchPm = switchPm {
                    switchPeer = ChatContextResultSwitchPeer(apiSwitchPeer: switchPm)
                }
                var webView: ChatContextResultWebView?
                if let switchWebView = switchWebView {
                    webView = ChatContextResultWebView(apiSwitchWebView: switchWebView)
                }
                let parsedResults = results.map({ ChatContextResult(apiResult: $0, queryId: queryId) })
                /*.filter({ result in
                    switch result {
                        case .internalReference:
                            return false
                        default:
                            return true
                    }
                })*/
                let mappedGeoPoint = geoPoint.flatMap { geoPoint -> ChatContextResultCollection.GeoPoint in
                    return ChatContextResultCollection.GeoPoint(latitude: geoPoint.0, longitude: geoPoint.1)
                }
                self.init(botId: botId, peerId: peerId, query: query, geoPoint: mappedGeoPoint, queryId: queryId, nextOffset: nextOffset, presentation: (flags & (1 << 0) != 0) ? .media : .list, switchPeer: switchPeer, webView: webView, results: parsedResults, cacheTimeout: cacheTime)
        }
    }
}

public func requestContextResults(engine: TelegramEngine, botId: EnginePeer.Id, query: String, peerId: EnginePeer.Id, offset: String = "", existingResults: ChatContextResultCollection? = nil, incompleteResults: Bool = false, staleCachedResults: Bool = false, limit: Int = 60) -> Signal<RequestChatContextResultsResult?, NoError> {
    return engine.messages.requestChatContextResults(botId: botId, peerId: peerId, query: query, offset: offset, incompleteResults: incompleteResults, staleCachedResults: staleCachedResults)
    |> `catch` { error -> Signal<RequestChatContextResultsResult?, NoError> in
        return .single(nil)
    }
    |> mapToSignal { resultsStruct -> Signal<RequestChatContextResultsResult?, NoError> in
        let results = resultsStruct?.results
        
        var collection = existingResults
        var updated: Bool = false
        if let existingResults = existingResults, let results = results {
            var newResults: [ChatContextResult] = []
            var existingIds = Set<String>()
            for result in existingResults.results {
                newResults.append(result)
                existingIds.insert(result.id)
            }
            for result in results.results {
                if !existingIds.contains(result.id) {
                    newResults.append(result)
                    existingIds.insert(result.id)
                    updated = true
                }
            }
            collection = ChatContextResultCollection(botId: existingResults.botId, peerId: existingResults.peerId, query: existingResults.query, geoPoint: existingResults.geoPoint, queryId: results.queryId, nextOffset: results.nextOffset, presentation: existingResults.presentation, switchPeer: existingResults.switchPeer, webView: existingResults.webView, results: newResults, cacheTimeout: existingResults.cacheTimeout)
        } else {
            collection = results
            updated = true
        }
        if let collection = collection, collection.results.count < limit, let nextOffset = collection.nextOffset, updated {
            let nextResults = requestContextResults(engine: engine, botId: botId, query: query, peerId: peerId, offset: nextOffset, existingResults: collection, limit: limit)
            if collection.results.count > 10 {
                return .single(RequestChatContextResultsResult(results: collection, isStale: resultsStruct?.isStale ?? false))
                |> then(nextResults)
            } else {
                return nextResults
            }
        } else if let collection = collection {
            return .single(RequestChatContextResultsResult(results: collection, isStale: resultsStruct?.isStale ?? false))
        } else {
            return .single(nil)
        }
    }
}
