protocol MessageAttribute {}

protocol TimeoutAttribute: MessageAttribute {
    var timeout: Int32 { get }
    var countdownBeginTime: Int32? { get }
}

struct AutoremoveTimeoutMessageAttribute: TimeoutAttribute {
    let timeout: Int32
    let countdownBeginTime: Int32?
}

struct AutoclearTimeoutMessageAttribute: TimeoutAttribute {
    let timeout: Int32
    let countdownBeginTime: Int32?
}

struct TextEntitiesMessageAttribute: MessageAttribute {
    let fixtureValue: String
}

struct DerivedDataMessageAttribute: MessageAttribute {
    let data: [String: String]
}

struct RichTextMessageAttribute: MessageAttribute {}
struct InlineBotMessageAttribute: MessageAttribute {}
struct OutgoingMessageInfoAttribute: MessageAttribute {}
struct OutgoingContentInfoMessageAttribute: MessageAttribute {}
struct ReplyMarkupMessageAttribute: MessageAttribute {}
struct OutgoingChatContextResultMessageAttribute: MessageAttribute {}
struct NotificationInfoMessageAttribute: MessageAttribute {}
struct OutgoingScheduleInfoMessageAttribute: MessageAttribute {}
struct OutgoingQuickReplyMessageAttribute: MessageAttribute {}
struct EmbeddedMediaStickersMessageAttribute: MessageAttribute {}
struct EmojiSearchQueryMessageAttribute: MessageAttribute {}
struct ForwardOptionsMessageAttribute: MessageAttribute {}
struct SendAsMessageAttribute: MessageAttribute {}
struct MediaSpoilerMessageAttribute: MessageAttribute {}
struct WebpagePreviewMessageAttribute: MessageAttribute {}
struct InvertMediaMessageAttribute: MessageAttribute {}
struct EffectMessageAttribute: MessageAttribute {}
struct ForwardVideoTimestampAttribute: MessageAttribute {}
struct PaidStarsMessageAttribute: MessageAttribute {}
struct SuggestedPostMessageAttribute: MessageAttribute {}
struct EphemeralOutgoingMessageAttribute: MessageAttribute {}

let fixtureAttributeKinds: [String: MessageAttribute] = [
    "richText": RichTextMessageAttribute(),
    "inlineBot": InlineBotMessageAttribute(),
    "outgoingInfo": OutgoingMessageInfoAttribute(),
    "outgoingContentInfo": OutgoingContentInfoMessageAttribute(),
    "replyMarkup": ReplyMarkupMessageAttribute(),
    "outgoingChatContextResult": OutgoingChatContextResultMessageAttribute(),
    "notificationInfo": NotificationInfoMessageAttribute(),
    "outgoingSchedule": OutgoingScheduleInfoMessageAttribute(),
    "outgoingQuickReply": OutgoingQuickReplyMessageAttribute(),
    "embeddedMediaStickers": EmbeddedMediaStickersMessageAttribute(),
    "emojiSearchQuery": EmojiSearchQueryMessageAttribute(),
    "forwardOptions": ForwardOptionsMessageAttribute(),
    "sendAs": SendAsMessageAttribute(),
    "mediaSpoiler": MediaSpoilerMessageAttribute(),
    "webpagePreview": WebpagePreviewMessageAttribute(),
    "invertMedia": InvertMediaMessageAttribute(),
    "effect": EffectMessageAttribute(),
    "forwardVideoTimestamp": ForwardVideoTimestampAttribute(),
    "paidStars": PaidStarsMessageAttribute(),
    "suggestedPost": SuggestedPostMessageAttribute()
]

func decodeFixtureAttribute(_ record: [String: Any]) -> MessageAttribute {
    let kind = record["kind"] as! String
    switch kind {
    case "ephemeral": return EphemeralOutgoingMessageAttribute()
    case "autoremove", "autoclear":
        let timeout = Int32(record["timeout"] as! Int)
        let countdown = (record["countdown"] as? Int).map { Int32($0) }
        if kind == "autoremove" {
            return AutoremoveTimeoutMessageAttribute(timeout: timeout, countdownBeginTime: countdown)
        }
        return AutoclearTimeoutMessageAttribute(timeout: timeout, countdownBeginTime: countdown)
    case "entities":
        return TextEntitiesMessageAttribute(fixtureValue: record["value"] as! String)
    case "derived":
        return DerivedDataMessageAttribute(data: record["data"] as! [String: String])
    default:
        guard let attribute = fixtureAttributeKinds[kind] else {
            preconditionFailure("Unknown fixture attribute: \(kind)")
        }
        return attribute
    }
}

func encodeFixtureAttribute(_ attribute: MessageAttribute?) -> Any {
    guard let attribute else { return NSNull() }
    switch attribute {
    case let timer as TimeoutAttribute:
        let kind = timer is AutoremoveTimeoutMessageAttribute ? "autoremove" : "autoclear"
        return [
            "kind": kind,
            "timeout": Int(timer.timeout),
            "countdown": timer.countdownBeginTime.map { Int($0) as Any } ?? NSNull()
        ] as [String: Any]
    case let entities as TextEntitiesMessageAttribute:
        return ["kind": "entities", "value": entities.fixtureValue]
    case let derived as DerivedDataMessageAttribute:
        return ["kind": "derived", "data": derived.data] as [String: Any]
    default:
        let attributeType = ObjectIdentifier(type(of: attribute))
        guard let kind = fixtureAttributeKinds.first(where: { ObjectIdentifier(type(of: $0.value)) == attributeType })?.key else {
            preconditionFailure("Unexpected fixture attribute: \(type(of: attribute))")
        }
        return ["kind": kind]
    }
}

func run(_ x: [String: Any]) -> Any {
    let operation = x["operation"] as! String
    let attributes = (x["attributes"] as! [[String: Any]]).map(decodeFixtureAttribute)
    let isSecretChat = x["secret"] as! Bool
    let peerTimeout = (x["peerTimeout"] as? Int).map { Int32($0) }
    switch operation {
    case "outgoing":
        return outgoingMessageAttributes(requestedAttributes: attributes, isSecretChat: isSecretChat, peerAutoremoveTimeout: peerTimeout).map { encodeFixtureAttribute($0) }
    case "resend":
        return attributes.map { encodeFixtureAttribute(resentMessageRequestedAttribute($0, isSecretChat: isSecretChat)) }
    case "roundTrip":
        let stored = outgoingMessageAttributes(requestedAttributes: attributes, isSecretChat: isSecretChat, peerAutoremoveTimeout: peerTimeout)
        let resend = stored.map { resentMessageRequestedAttribute($0, isSecretChat: isSecretChat) }
        let currentPeerTimeout = (x["currentPeerTimeout"] as? Int).map { Int32($0) }
        let requeued = outgoingMessageAttributes(requestedAttributes: resend.compactMap { $0 }, isSecretChat: isSecretChat, peerAutoremoveTimeout: currentPeerTimeout)
        return [
            "stored": stored.map { encodeFixtureAttribute($0) },
            "resend": resend.map(encodeFixtureAttribute),
            "requeued": requeued.map { encodeFixtureAttribute($0) }
        ]
    default:
        preconditionFailure("Unknown fixture operation: \(operation)")
    }
}
